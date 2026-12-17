///|
/// Store the latest observation even when there are no subscribers. All
/// observers see the same public state. The transport only retains a copy.
let observed : Ref[@rescue.Observation] = Ref({ media: Missing, stage: Idle, })

///|
#borrow(data)
extern "C" fn broadcast(data : Bytes, size : Int32) -> Unit = "publish_event"

///|
#borrow(header)
extern "C" fn observe(header : Bytes, size : Int32) -> Int32 = "observe_events"

///|
#export_name("poll_event")
pub fn poll_event(elapsed : UInt32, pending : Int32) -> Int32 {
  poll_code(@rescue.event_poll(elapsed, pending=pending != 0))
}

///|
fn publish(stage : @rescue.Stage, media? : @rescue.Media) -> Unit {
  let previous = observed.val
  if media is None && previous.stage == stage {
    return
  }
  let next : @rescue.Observation = {
    media: media.unwrap_or(previous.media),
    stage,
  }
  observed.val = next
  let frame = @ascii.encode("data: " + next.encode() + "\n\n")
  broadcast(frame, frame.length())
}

///|
fn subscribe() -> Unit {
  let header = b"HTTP/1.0 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
  if observe(header, header.length()) != 0 {
    reply(b"HTTP/1.0 503 Unavailable\r\nConnection: close\r\n\r\n", b"")
  }
}
