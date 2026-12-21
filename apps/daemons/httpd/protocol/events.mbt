///|
pub const MAX_SELECTION = 4096

///|
pub const EVENT_STREAM = "text/event-stream"

///|
pub const MAX_EVENT = 131072

///|
/// Only an admitted observation can switch to a sequence of length-prefixed
/// UTF-8 records. A lost channel terminates the subscription.
pub fn event_size(prefix : Bytes) -> Int32 raise {
  guard prefix is [i32be(n)] && n > 0 && n <= MAX_EVENT else {
    fail("invalid event length")
  }
  n
}

///|
pub fn event_packet(frame : @model.Frame) -> Bytes raise {
  let payload = @utf8.encode(frame.encode())
  guard payload.length() <= MAX_EVENT else { fail("oversized event") }
  let buf = @buffer.Buffer()
  buf.write_int_be(payload.length())
  buf.write_bytesview(payload)
  buf.to_bytes()
}

///|
pub fn event_data(payload : Bytes) -> Bytes raise {
  @utf8.encode(@sse.Event::of(@utf8.decode(payload)).encode())
}
