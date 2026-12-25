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
fn poll_event(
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
  flush_observers()
}

///|
fn subscribe() -> Unit {
  let header = b"HTTP/1.0 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
  if observe(header, header.length()) != 0 {
    reply(b"HTTP/1.0 503 Unavailable\r\nConnection: close\r\n\r\n", b"")
  }
}

///|
#borrow(state)
extern "C" fn observer_state(i : Int32, state : FixedArray[UInt32]) -> Int32 = "observer_state"

///|
extern "C" fn observer_apply(i : Int32, now : UInt32, action : Int32) -> Unit = "observer_apply"

///|
let observer_info : FixedArray[UInt32] = FixedArray::make(4, 0U)

///|
fn flush_observers() -> Unit {
  let s = observer_info
  let now = now_ms()
  for i = 0; ; i = i + 1 {
    match observer_state(i, s) {
      -1 => break
      0 => continue
      _ =>
        observer_apply(
          i,
          now,
          poll_event(
            now - s[0],
            s[1].reinterpret_as_int(),
            s[2].reinterpret_as_int(),
            s[3].reinterpret_as_int(),
          ),
        )
    }
  }
}
