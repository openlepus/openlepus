///|
/// In-process changes to a reader's subscription.
#derive(Eq)
pub(all) enum Command {
  Subscribe(Array[@model.Topic])
  Unsubscribe(Array[@model.Topic])
  Refresh
  WatchHistory(UInt64)
  UnwatchHistory
}

///|
#derive(Eq)
priv enum Source {
  Events
  Host
  Network
}

///|
/// Keep a single latest sample. Compare against the last *delivered* values
/// rather than a previous poll, so slow readers do not lose intervening changes.
priv struct Mailbox {
  mut source : Source
  ready : @async.Cond
  mut pending : Reading
  mut previous : @model.Values?
  // Set only after reporting Unavailable to a maintenance subscriber.
  mut outage : Bool
}

///|
fn Mailbox::offer(self : Mailbox, reading : Reading) -> Unit {
  self.pending = reading
  if reading is Failed {
    self.previous = None
  }
  self.ready.signal()
}

///|
fn Mailbox::reading(self : Mailbox) -> Reading {
  if self.source == Network && self.pending is Sample(_, None) {
    Failed
  } else {
    self.pending
  }
}

///|
struct Subscription {
  batch : Bool
  hub : Hub
  id : UInt64
  topics : @set.Set[@model.Topic]
  mailbox : Mailbox
  mut view : HistoryView?
  mut revision : UInt64
  mut closed : Bool
}

///|
/// Create a client without starting collection. Call close on disconnect.
pub fn Hub::connect(self : Hub, batch~ : Bool = false) -> Subscription {
  self.next_id += 1UL
  {
    hub: self,
    batch,
    id: self.next_id,
    topics: @set.Set([]),
    view: None,
    mailbox: {
      ready: @async.Cond(),
      pending: Waiting,
      previous: None,
      outage: false,
      source: Events,
    },
    revision: 0UL,
    closed: false,
  }
}

///|
/// Change the selection atomically. Changes and refreshes force a full snapshot.
pub fn Subscription::apply(self : Subscription, command : Command) -> Unit {
  guard !self.closed else { return }
  let before = self.topics.length()
  let network_active = self.hub.wants_network()
  match command {
    WatchHistory(id) => return self.watch(Some(id))
    UnwatchHistory => return self.watch(None)
    Subscribe(topics) =>
      for topic in topics {
        self.topics.insert(topic)
      }
    Unsubscribe(topics) =>
      for topic in topics {
        self.topics.remove(topic)
      }
    Refresh => ()
  }
  if before == self.topics.length() && command != Refresh {
    return
  }
  self.mailbox.previous = None
  if !self.topics.contains(Maintenance) {
    self.end_outage()
  }
  if self.topics.is_empty() {
    if before > 0 {
      self.hub.detach(self.id)
    }
    self.mailbox.pending = Waiting
    return
  }
  self.mailbox.source = if self.topics.contains(Network) {
    Network
  } else if self.topics.length() == 1 && self.topics.contains(Maintenance) {
    Events
  } else {
    Host
  }
  // A finite batch can use the previous raw counters after an idle gap
  // only within the usual two-period window. Always sample the device
  // again. A new continuous subscription starts with no baseline.
  if !network_active && self.mailbox.source == Network && !self.batch {
    self.hub.last_wan = None
  }
  if before == 0 {
    self.hub.attach(self.id, self.mailbox)
  }
  if network_active && !self.hub.wants_network() {
    self.hub.last_wan = None
  }
  if self.mailbox.source == Events {
    self.mailbox.offer(EventsOnly)
    return
  }
  let latest = self.hub.latest()
  if latest is EventsOnly ||
    (
      self.mailbox.source == Network &&
      latest is Sample(_, _) &&
      (
        !network_active ||
        latest is Sample(_, None) ||
        self.hub.invalidated ||
        self.hub.reading_network
      )
    ) {
    // The cached reading may predate a period without network subscribers.
    // Wait for a fresh view instead of reporting a false outage.
    self.mailbox.pending = Waiting
    if !self.hub.reading_network {
      self.hub.invalidate()
    }
    return
  }
  self.mailbox.offer(latest)
}

///|
/// Idempotently release all topics and wake a blocked reader.
pub fn Subscription::close(self : Subscription) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.watch(None)
  if !self.topics.is_empty() {
    self.hub.detach(self.id, batch=self.batch)
  }
  self.mailbox.ready.signal()
}

///|
fn Subscription::end_outage(self : Subscription) -> Unit {
  self.mailbox.outage = false
  if self.view is Some(view) {
    view.progress = None
  }
}

///|
/// Wait for this client's next message. Only one writer should drain a client.
pub async fn Subscription::next(self : Subscription) -> @model.Frame {
  while !self.closed {
    let waiting = self.mailbox.pending is Waiting
    let update = if waiting &&
      self.mailbox.previous is Some(last) &&
      last.maintenance is Some(stage) &&
      stage != self.hub.maintenance {
      Some({ ..last, maintenance: Some(self.hub.maintenance), })
    } else {
      None
    }
    if self.view is Some(view) {
      // A recovery snapshot carries the latest stage itself. During an
      // outage, alternate progress with repeated failed samples. History
      // still gets every other turn when all three sources stay busy.
      let progress = self.mailbox.outage &&
        view.progress != Some(self.hub.maintenance) &&
        (waiting || (!view.progress_sent && self.mailbox.reading() is Failed))
      if view.pending is Some(frame) {
        if view.yielded || (waiting && update is None && !progress) {
          view.pending = None
          view.yielded = false
          return frame
        }
        view.yielded = true
      }
      if progress {
        view.progress = Some(self.hub.maintenance)
        view.progress_sent = true
        return Progress(view.id, self.hub.maintenance)
      }
    }
    if update is Some(values) {
      return self.deliver(values)
    }
    if !waiting {
      break
    }
    self.mailbox.ready.wait()
  }
  guard !self.closed else { fail("subscription closed") }
  let reading = self.mailbox.reading()
  self.mailbox.pending = Waiting
  if reading is EventsOnly {
    return self.deliver({
      hostname: None,
      uptime_seconds: None,
      memory: None,
      network: None,
      maintenance: Some(self.hub.maintenance),
    })
  }
  guard reading is Sample(sample, network) else {
    self.mailbox.previous = None
    self.mailbox.outage = self.topics.contains(Maintenance)
    if self.view is Some(view) {
      view.progress_sent = false
    }
    return Unavailable
  }
  let values : @model.Values = {
    maintenance: if self.topics.contains(Maintenance) {
      Some(self.hub.maintenance)
    } else {
      None
    },
    network: if self.topics.contains(Network) {
      network
    } else {
      None
    },
    hostname: if self.topics.contains(Hostname) {
      Some(sample.hostname)
    } else {
      None
    },
    uptime_seconds: if self.topics.contains(Uptime) {
      Some(sample.uptime_seconds)
    } else {
      None
    },
    memory: if self.topics.contains(Memory) {
      Some({
        total_bytes: sample.memory_total_bytes,
        available_bytes: sample.memory_available_bytes,
      })
    } else {
      None
    },
  }
  self.deliver(values)
}

///|
fn[T : Eq] changed(now : T?, old : T?) -> T? {
  if now == old {
    None
  } else {
    now
  }
}

///|
fn Subscription::deliver(
  self : Subscription,
  values : @model.Values,
) -> @model.Frame {
  let previous = self.mailbox.previous
  if self.mailbox.outage {
    self.end_outage()
  }
  if previous == Some(values) {
    return Heartbeat
  }
  self.mailbox.previous = Some(values)
  self.revision += 1UL
  guard previous is Some(old) else { return Snapshot(self.revision, values) }
  // Restore controls together with the clock and maintenance state, even
  // when the settings themselves have not changed since loss of control.
  if values.restores_control(old) {
    return Snapshot(self.revision, values)
  }
  Update(self.revision, {
    network: changed(values.network, old.network),
    hostname: changed(values.hostname, old.hostname),
    uptime_seconds: changed(values.uptime_seconds, old.uptime_seconds),
    memory: changed(values.memory, old.memory),
    maintenance: changed(values.maintenance, old.maintenance),
  })
}
