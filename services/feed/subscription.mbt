///|
/// Keep a single latest sample. Compare against the last *delivered* values
/// rather than a previous poll, so slow readers do not lose intervening changes.
priv struct Mailbox {
  ready : @async.Cond
  mut pending : Reading
  mut previous : @model.Values?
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
struct Subscription {
  hub : Hub
  id : UInt64
  topics : @set.Set[@model.Topic]
  mailbox : Mailbox
  mut revision : UInt64
  mut closed : Bool
}

///|
/// Create a client without starting collection. Call close on disconnect.
pub fn Hub::connect(self : Hub) -> Subscription {
  self.next_id += 1UL
  {
    hub: self,
    id: self.next_id,
    topics: @set.Set([]),
    mailbox: { ready: @async.Cond(), pending: Waiting, previous: None, },
    revision: 0UL,
    closed: false,
  }
}

///|
/// Change the selection atomically. Changes and refreshes force a full snapshot.
pub fn Subscription::apply(
  self : Subscription,
  command : @model.Command,
) -> Unit {
  guard !self.closed else { return }
  let before = self.topics.length()
  match command {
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
  if self.topics.is_empty() {
    if before > 0 {
      self.hub.detach(self.id)
    }
    self.mailbox.pending = Waiting
    return
  }
  if before == 0 {
    self.hub.attach(self.id, self.mailbox)
  }
  self.mailbox.offer(self.hub.latest())
}

///|
/// Idempotently release all topics and wake a blocked reader.
pub fn Subscription::close(self : Subscription) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  if !self.topics.is_empty() {
    self.hub.detach(self.id)
  }
  self.mailbox.ready.signal()
}

///|
/// Wait for this client's next message. Only one writer should drain a client.
pub async fn Subscription::next(self : Subscription) -> @model.Frame {
  while !self.closed && self.mailbox.pending is Waiting {
    self.mailbox.ready.wait()
  }
  guard !self.closed else { fail("subscription closed") }
  let reading = self.mailbox.pending
  self.mailbox.pending = Waiting
  guard reading is Sample(sample, network) else { return Unavailable }
  if self.topics.contains(Network) && network is None {
    self.mailbox.previous = None
    return Unavailable
  }
  let values : @model.Values = {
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
  let previous = self.mailbox.previous
  if previous == Some(values) {
    return Heartbeat
  }
  self.mailbox.previous = Some(values)
  self.revision += 1UL
  guard previous is Some(old) else { return Snapshot(self.revision, values) }
  Update(self.revision, {
    network: if values.network == old.network {
      None
    } else {
      values.network
    },
    hostname: if values.hostname == old.hostname {
      None
    } else {
      values.hostname
    },
    uptime_seconds: if values.uptime_seconds == old.uptime_seconds {
      None
    } else {
      values.uptime_seconds
    },
    memory: if values.memory == old.memory {
      None
    } else {
      values.memory
    },
  })
}
