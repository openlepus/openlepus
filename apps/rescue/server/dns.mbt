///|
#borrow(src)
extern "C" fn write_frame(dst : Frame, src : Bytes, n : UInt64) -> Frame = "memcpy"

///|
/// The recovery name exists only for the current firmware session.
let dns_records : Ref[Array[@dns.Record]?] = Ref(None)

///|
#export_name("dns_start")
pub fn dns_start() -> Int32 {
  guard dns_records.val is None &&
    @dns.Record::new("rescue.test", A(RESCUE_ADDRESS), ttl=0U) is Some(record) else {
    return -1
  }
  dns_records.val = Some([record])
  0
}

///|
#export_name("dns_stop")
pub fn dns_stop() -> Int32 {
  dns_records.val = None
  0
}

///|
/// The adapter lends two prefix bytes. Reject oversized frames before
/// waiting for a body. The parser silently consumes short nonempty ones.
#export_name("dns_tcp_length")
pub fn dns_tcp_length(high : Int32, low : Int32, available : Int32) -> Int32 {
  guard @dns.tcp_length(high.to_byte(), low.to_byte(), min=1, max=@dns.MAX_UDP)
    is Some(size) else {
    return -1
  }
  if size + 2 <= available {
    size
  } else {
    0
  }
}

///|
#export_name("dns_tcp_poll")
pub fn dns_tcp_poll(
  partial_ms : UInt32,
  idle_ms : UInt32,
  received : Int32,
  complete : Int32,
  pending : Int32,
  ended : Int32,
) -> Int32 {
  let action = @rescue.dns_poll(
    partial_ms,
    idle_ms,
    partial=received != complete,
    complete=complete != 0,
    pending=pending != 0,
    ended=ended != 0,
  )
  // Distinguish a drained FIN from a complete query awaiting its turn.
  match action {
    Ready if complete == 0 => 2
    _ => poll_code(action)
  }
}

///|
/// Accept one unframed message. Return a complete wire reply for the
/// selected transport, zero for silence or a negative value on error.
#export_name("dns_answer")
pub fn dns_answer(
  input : Frame,
  size : Int32,
  tcp : Int32,
  output : Frame,
  size_cap : Int32,
) -> Int32 {
  guard dns_records.val is Some(records) &&
    size >= 0 &&
    size <= @dns.MAX_UDP &&
    tcp is (0 | 1) else {
    return -1
  }
  let data = frame_bytes(input, size)
  guard @dns.local_reply(data[:], records[:], tcp=tcp == 1) is Some(reply) else {
    return 0
  }
  let wire = if tcp == 1 {
    guard @dns.tcp_frame(reply) is Some(frame) else { return -1 }
    frame
  } else {
    reply
  }
  guard wire.length() <= size_cap else { return -1 }
  ignore(write_frame(output, wire, wire.length().to_uint64()))
  wire.length()
}
