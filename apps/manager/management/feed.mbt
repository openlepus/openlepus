///|
/// Only a complete read-only selection can open a feed. Report an explicit
/// rejection so other HTTP errors cannot disable history in the client.
pub fn invalid_selection() -> ResultBody {
  let body = b"Invalid dashboard selection"
  {
    head: @protocol.Answer::new(
      400,
      body.length(),
      code="invalid_selection",
      mime="text/plain",
    ),
    body,
  }
}

///|
pub async fn selection(body : &@io.BinaryReader) -> @model.Selection? {
  guard read_body(body, limit=@protocol.MAX_SELECTION) is Some(data) else {
    return None
  }
  Some(@model.Selection::decode(@utf8.decode(data))) catch {
    _ => None
  }
}

///|
pub fn subscribe(
  hub : @feed.Hub,
  choice : @model.Selection,
) -> @feed.Subscription {
  let sub = hub.connect()
  sub.apply(Subscribe(choice.topics))
  if choice.watch is Some(id) {
    sub.apply(WatchHistory(id))
  }
  sub
}

///|
async fn observe(
  stream : @raw_fd.RawFdStream,
  hub : @feed.Hub,
  choice : @model.Selection,
  revision : String,
) -> Unit {
  let sub = subscribe(hub, choice)
  defer sub.close()
  @async.with_timeout(5000, () => {
    stream.write(
      @protocol.Answer::new(200, 0, mime=@protocol.EVENT_STREAM, revision~).encode(),
    )
  })
  @async.any([
    () => ignore(stream.read()),
    () => {
      while true {
        let packet = @protocol.event_packet(sub.next())
        @async.with_timeout(5000, () => stream.write(packet))
      }
    },
  ])
}
