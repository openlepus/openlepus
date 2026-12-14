///|
priv enum Reading {
  Waiting
  Failed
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
  network : async () -> @model.NetworkSample?
  runtime : @service.Runtime[CollectorConfig, Reading]
  demand : @async.Cond
  readers : Map[UInt64, Mailbox]
  mut next_id : UInt64
  mut collecting : Bool
}

///|
/// Share one collector among all clients of a server.
pub fn Hub::Hub(
  sample : async () -> @model.SystemStatus,
  network~ : async () -> @model.NetworkSample? = () => None,
  interval_ms~ : Int32 = 1000,
) -> Hub {
  let config : CollectorConfig = {
    interval_ms: interval_ms.max(1),
    network_timeout_ms: 500,
  }
  {
    sample,
    network,
    runtime: @service.Runtime::new(config, accepts=c => {
      c.interval_ms > 0 && c.network_timeout_ms > 0
    }).unwrap(),
    demand: @async.Cond(),
    readers: {},
    next_id: 0UL,
    collecting: false,
  }
}

///|
/// Count validated observations and failures once per tick, not per client.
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
fn Hub::detach(self : Hub, id : UInt64) -> Unit {
  self.readers.remove(id)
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
fn Hub::publish(self : Hub, reading : Reading, epoch? : UInt64) -> Unit {
  let value = match reading {
    Waiting => return
    Failed => None
    Sample(_, _) => Some(reading)
  }
  guard self.runtime.publish(
    epoch.unwrap_or(self.runtime.snapshot().epoch),
    value,
  ) else {
    return
  }
  for _, reader in self.readers {
    reader.offer(reading)
  }
}

///|
async fn Hub::collect(self : Hub, config : CollectorConfig) -> Reading {
  // New subscribers wait for the pending tick rather than receiving stale data.
  self.collecting = true
  defer {
    self.collecting = false
  }
  try {
    let status = @async.with_timeout(config.interval_ms, self.sample)
    status.validate()
    let network = @async.with_timeout(config.network_timeout_ms, self.network) catch {
      _ => None
    }
    Sample(status, network)
  } catch {
    _ => Failed
  }
}

///|
/// The final unsubscribe invalidates in-flight work before cancelling it.
pub async fn Hub::run(self : Hub) -> Unit {
  while true {
    while self.readers.is_empty() {
      self.demand.wait()
    }
    let epoch = self.runtime.snapshot().epoch
    let config = self.runtime.config()
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true) <| () => {
        while epoch == self.runtime.snapshot().epoch {
          let tick = @async.Timer(config.interval_ms)
          let reading = self.collect(config)
          guard epoch == self.runtime.snapshot().epoch else { return }
          self.publish(reading, epoch~)
          tick.wait()
        }
      }
      while epoch == self.runtime.snapshot().epoch {
        self.demand.wait()
      }
    })
  }
}
