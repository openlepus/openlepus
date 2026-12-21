///|
/// A live stream and every finite batch start with a complete selection.
/// The page owns the reconnect clock. Ignore server retry hints and IDs.
fn Client::observe(self : Client) -> Unit {
  self.phase = Connected
  self.parser.reset()
  self.buffered = 0
  self.batch_end = false
  self.watch_pending = self.watching
  let choice : @model.Selection = {
    topics: self.topics,
    watch: if self.watching {
      Some(self.watch_id)
    } else {
      None
    },
  }
  (self.emit)(Observe(self.session, choice.encode()))
}

///|
pub fn Client::chunk(self : Client, id : Int32, text : String) -> Unit {
  guard id == self.session && self.phase is Connected else { return }
  // Bound even an unterminated event. The browser adapter delivers at
  // most 64 Ki UTF-16 units per callback.
  self.buffered += text.length()
  guard self.buffered <= 262144 else { return self.disconnected(id) }
  let events = self.parser.push(text[:])
  if !events.is_empty() {
    self.buffered = text.length()
  }
  for event in events {
    guard id == self.session && self.phase is Connected else { return }
    if self.batch_end {
      return self.disconnected(id)
    }
    match event.kind {
      Some("message") => self.message(id, event.data)
      Some("batch-end") if event.data == "next" &&
        (self.sample is Some(_) || self.outage) => self.batch_end = true
      _ => self.disconnected(id)
    }
  }
}

///|
pub fn Client::ended(self : Client, id : Int32, invalid : Bool) -> Unit {
  guard id == self.session && self.phase is Connected else { return }
  if invalid || !self.batch_end {
    return self.disconnected(id, invalid_selection=invalid)
  }
  // Do not clear the page or extend freshness just because a short
  // HTTP/1.1 response completed. Require a new baseline for every batch.
  self.session += 1
  self.revision = 0UL
  self.sample = None
  self.outage = false
  (self.emit)(NextBatch(self.session))
}

///|
pub fn Client::next_batch(self : Client, id : Int32) -> Unit {
  if id == self.session && self.phase is Connected && self.batch_end {
    self.observe()
  }
}
