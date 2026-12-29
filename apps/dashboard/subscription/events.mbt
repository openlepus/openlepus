///|
/// Each stream starts with a complete selection.
/// The page owns the reconnect clock. Ignore server retry hints and IDs.
fn Client::observe(self : Client) -> Unit {
  self.phase = Connected
  self.parser.reset()
  self.buffered = 0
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
  guard self.current(id) else { return }
  // Bound even an unterminated event. The browser adapter delivers at
  // most 64 Ki UTF-16 units per callback.
  self.buffered += text.length()
  guard self.buffered <= 262144 else { return self.disconnected(id) }
  let events = self.parser.push(text[:])
  if !events.is_empty() {
    self.buffered = text.length()
  }
  for event in events {
    guard self.current(id) else { return }
    match event.kind {
      Some("message") => self.message(id, event.data)
      _ => self.disconnected(id)
    }
  }
}

///|
pub fn Client::ended(self : Client, id : Int32, invalid : Bool) -> Unit {
  guard self.current(id) else { return }
  self.disconnected(id, invalid_selection=invalid)
}
