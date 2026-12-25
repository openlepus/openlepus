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
pub fn poll_event(
  elapsed : UInt32,
  pending : Int32,
  ended : Int32,
  writable : Int32,
) -> Int32 {
  guard ended == 0 else { return -1 }
  match @rescue.event_poll(elapsed, pending=pending != 0) {
    Ready if writable == 0 => 0
    action => poll_code(action)
  }
}

///|
fn publish(stage : @rescue.Stage, media? : @rescue.Media) -> Unit {
  guard observed.val.advance(stage, media) is Some(next) else { return }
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
