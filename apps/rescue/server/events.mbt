///|
/// Store the latest observation even when there are no subscribers. All
/// observers see the same public state. The transport only retains a copy.
let observed : Ref[@rescue.Observation] = Ref({ media: Missing, stage: Idle, })

///|
extern "C" fn observer_capacity() -> Int32 = "observer_capacity"

///|
let pending : FixedArray[Bool] = FixedArray::make(observer_capacity(), false)

///|
let latest : Ref[Bytes] = Ref(b"")

///|
#borrow(header, frame)
extern "C" fn observe(
  header : Bytes,
  size : Int32,
  frame : Bytes,
  n : Int32,
) -> Int32 = "observe_events"

///|
fn poll_event(
  elapsed : UInt32,
  pending : Bool,
  ended : Int32,
  writable : Int32,
) -> Int32 {
  guard ended == 0 else { return -1 }
  match @rescue.event_poll(elapsed, pending~) {
    Ready if writable == 0 => 0
    action => poll_code(action)
  }
}

///|
fn publish(stage : @rescue.Stage, media? : @rescue.Media) -> Unit {
  guard observed.val.advance(stage, media) is Some(next) else { return }
  observed.val = next
  let frame = @ascii.encode("data: " + next.encode() + "\n\n")
  guard frame.length() <= 96 else { return }
  latest.val = frame
  pending.fill(true)
  flush_observers()
}

///|
fn subscribe() -> Unit {
  let header = b"HTTP/1.0 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
  let frame = latest.val
  let i = observe(header, header.length(), frame, frame.length())
  if i >= 0 {
    // The initial reply already includes the snapshot, even on a reused slot.
    pending[i] = false
  } else if i == -1 {
    reply(b"HTTP/1.0 503 Unavailable\r\nConnection: close\r\n\r\n", b"")
  }
}

///|
#borrow(state)
extern "C" fn observer_state(i : Int32, state : FixedArray[UInt32]) -> Int32 = "observer_state"

///|
#borrow(frame)
extern "C" fn observer_apply(
  i : Int32,
  now : UInt32,
  action : Int32,
  frame : Bytes,
  n : Int32,
) -> Bool = "observer_apply"

///|
let observer_info : FixedArray[UInt32] = FixedArray::make(3, 0U)

///|
fn flush_observers() -> Unit {
  let s = observer_info
  let now = now_ms()
  for i in 0..<pending.length() {
    if observer_state(i, s) <= 0 {
      pending[i] = false
      continue
    }
    let action = poll_event(
      now - s[0],
      pending[i],
      s[1].reinterpret_as_int(),
      s[2].reinterpret_as_int(),
    )
    let frame = latest.val
    if action != 0 && observer_apply(i, now, action, frame, frame.length()) {
      pending[i] = false
    }
  }
}
