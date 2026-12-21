///|
priv enum Reading {
  Waiting
  Failed
  EventsOnly
  Sample(@model.SystemStatus, @model.NetworkSample?)
}

///|
priv struct CollectorConfig {
  interval_ms : Int32
  network_timeout_ms : Int32
}

///|
struct Hub {
  sample : async () -> @model.SystemStatus
  network : async () -> @metrics.NetworkReading?
  network_generation : () -> UInt64
  history : HistoryFeed
  mut generation : UInt64
  mut reading_network : Bool
  mut last_wan : @model.WanCounters?
  runtime : @service.Runtime[CollectorConfig, Reading]
  demand : @async.Cond
  wake : @async.Cond
  mut invalidated : Bool
  mut maintenance : @model.Maintenance
  readers : Map[UInt64, Mailbox]
  mut next_id : UInt64
  mut collecting : Bool
}

///|
/// Share one collector among all clients of a server.
pub fn Hub::Hub(
  sample : async () -> @model.SystemStatus,
  network~ : async () -> @metrics.NetworkReading? = () => None,
  network_generation~ : () -> UInt64 = () => 0UL,
  history~ : async () -> @model.Journal? = () => None,
  watch_history~ : async (() -> Unit) -> Unit = _ => (),
  interval_ms~ : Int32 = 1000,
) -> Hub {
  let config : CollectorConfig = {
    interval_ms: interval_ms.max(1),
    network_timeout_ms: 500,
  }
  {
    sample,
    network,
    network_generation,
    history: HistoryFeed::new(history, watch_history),
    generation: 0UL,
    reading_network: false,
    last_wan: None,
    runtime: @service.Runtime::new(config, accepts=c => {
      c.interval_ms > 0 && c.network_timeout_ms > 0
    }).unwrap(),
    demand: @async.Cond(),
    wake: @async.Cond(),
    invalidated: false,
    maintenance: Idle,
    readers: {},
    next_id: 0UL,
    collecting: false,
  }
}

///|
/// Count validated observations and failures once per publication.
pub fn Hub::metrics(self : Hub) -> @service.Metrics {
  self.runtime.snapshot().metrics
}

///|
fn Hub::attach(self : Hub, id : UInt64, reader : Mailbox) -> Unit {
  self.readers[id] = reader
  if self.readers.length() == 1 {
    self.runtime.start()
    self.demand.signal()
  }
}

///|
fn Hub::detach(self : Hub, id : UInt64, batch~ : Bool = false) -> Unit {
  let network = self.readers.get(id) is Some({ source: Network, .. })
  self.readers.remove(id)
  if network && !batch && !self.wants_network() {
    self.last_wan = None
  }
  if self.readers.is_empty() {
    self.runtime.stop()
    self.demand.signal()
  }
}

///|
fn Hub::latest(self : Hub) -> Reading {
  if self.collecting {
    return Waiting
  }
  let state = self.runtime.snapshot()
  if state.failed {
    Failed
  } else {
    state.value.unwrap_or(Waiting)
  }
}

///|
fn Hub::publish(
  self : Hub,
  reading : Reading,
  epoch? : UInt64,
  network_only~ : Bool = false,
) -> Unit {
  let value = match reading {
    Waiting => return
    Failed => None
    EventsOnly | Sample(_, _) => Some(reading)
  }
  guard self.runtime.publish(
    epoch.unwrap_or(self.runtime.snapshot().epoch),
    value,
  ) else {
    return
  }
  for _, reader in self.readers {
    if reading is EventsOnly && reader.source != Events {
      self.invalidate()
      continue
    }
    if !network_only || reader.source == Network {
      reader.offer(if reader.source == Events { EventsOnly } else { reading })
    }
  }
}

///|
fn Hub::wants_network(self : Hub) -> Bool {
  self.readers.values().any(reader => reader.source == Network)
}

///|
/// An operation belongs to the device, including while no browser is open.
/// A reader with a pending sample will pick up the latest stage at delivery.
/// Other subscribers can receive it immediately, even during a slow poll.
pub fn Hub::publish_maintenance(self : Hub, stage : @model.Maintenance) -> Unit {
  guard stage != self.maintenance else { return }
  self.maintenance = stage
  for id, reader in self.readers {
    if reader.pending is Waiting &&
      (
        reader.previous is Some({ maintenance: Some(_), .. }) ||
        (reader.outage && self.history.views.get(id) is Some(_))
      ) {
      reader.ready.signal()
    }
  }
}

///|
/// Any network producer can request a fresh snapshot. A single pending bit
/// bounds bursts, including events arriving during a read.
pub fn Hub::network_changed(self : Hub) -> Unit {
  if self.wants_network() {
    self.invalidate()
  }
}

///|
fn Hub::invalidate(self : Hub) -> Unit {
  self.invalidated = true
  self.wake.signal()
}

///|
async fn Hub::read_network(
  self : Hub,
  config : CollectorConfig,
) -> @model.NetworkSample? {
  self.invalidated = false
  guard self.wants_network() else { return None }
  self.reading_network = true
  defer {
    self.reading_network = false
  }
  let reading = @async.with_timeout(config.network_timeout_ms, self.network) catch {
    _ => None
  }
  guard reading is Some({ state, sample, }) && self.wants_network() else {
    self.last_wan = None
    return None
  }
  // A new provider, or recovery from an unreadable snapshot, must also
  // replace a slow reader's pending value even if the rows are identical.
  let generation = (self.network_generation)()
  if self.generation != generation {
    self.generation = generation
    for _, reader in self.readers {
      if reader.source == Network {
        reader.pending = Waiting
        reader.previous = None
      }
    }
  }
  // Events can arrive between ticks. Measure once per actual observation
  // and never interpolate across a missed collection or a long suspension.
  let traffic = match (self.last_wan, sample) {
    (Some(previous), Some(next)) =>
      next.since(previous, max_ms=config.interval_ms.to_uint64() * 2UL)
    _ => None
  }
  self.last_wan = sample
  Some({ ..state, traffic, })
}

///|
async fn Hub::collect(self : Hub, config : CollectorConfig) -> Reading {
  // Event-only subscriptions need liveness but no kernel or network reads.
  if self.readers.values().all(reader => reader.source == Events) {
    return EventsOnly
  }
  // New subscribers wait for the pending tick rather than receiving stale data.
  self.collecting = true
  defer {
    self.collecting = false
  }
  try {
    let status = @async.with_timeout(config.interval_ms, self.sample)
    status.validate()
    Sample(status, self.read_network(config))
  } catch {
    _ => {
      self.last_wan = None
      Failed
    }
  }
}

///|
/// Refresh changed network state between ticks without resampling host metrics
/// or postponing the next periodic reconciliation.
async fn Hub::between_ticks(
  self : Hub,
  epoch : UInt64,
  until : Int64,
  config : CollectorConfig,
) -> Unit {
  while self.runtime.snapshot().epoch == epoch {
    let remaining = until - @async.now()
    guard remaining > 0 else { return }
    if !self.invalidated {
      let ms = remaining.min(config.interval_ms.to_int64()).to_int()
      // Entering the timeout scope can yield before the waiter is registered.
      // Recheck the bit there to avoid missing a concurrent notification.
      guard @async.with_timeout_opt(ms, () => {
          if !self.invalidated {
            self.wake.wait()
          }
        })
        is Some(_) else {
        return
      }
      continue
    }
    self.invalidated = false
    if self.latest() is EventsOnly {
      // A sampled topic joined a previously event-only feed.
      return
    }
    guard self.latest() is Sample(host, old) && self.wants_network() else {
      continue
    }
    let next = self.read_network(config)
    if next != old ||
      self.readers
      .values()
      .any(reader => {
        reader.source == Network &&
        reader.previous is None &&
        reader.pending is Waiting
      }) {
      self.publish(Sample(host, next), epoch~, network_only=true)
    }
  }
}

///|
/// The final unsubscribe invalidates in-flight work before cancelling it.
pub async fn Hub::run(self : Hub) -> Unit {
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => self.history.run())
    self.run_state()
  })
}

///|
async fn Hub::run_state(self : Hub) -> Unit {
  while true {
    while self.readers.is_empty() {
      self.demand.wait()
    }
    let epoch = self.runtime.snapshot().epoch
    let config = self.runtime.config()
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true) <| () => {
        while epoch == self.runtime.snapshot().epoch {
          let until = @async.now() + config.interval_ms.to_int64()
          let reading = self.collect(config)
          guard epoch == self.runtime.snapshot().epoch else { return }
          self.publish(reading, epoch~)
          self.between_ticks(epoch, until, config)
        }
      }
      while epoch == self.runtime.snapshot().epoch {
        self.demand.wait()
      }
    })
  }
}
