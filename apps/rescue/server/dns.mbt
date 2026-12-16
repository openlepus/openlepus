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
/// lwIP owns TCP framing. Bound both transports to one datagram-sized
/// message per call. Zero means no reply, negative means adapter error.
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
  let reply = match @dns.parse(data[:]) {
    Ignore => return 0
    Respond(packet) => packet
    Ask(query) =>
      match query.answer_local(records[:], tcp=tcp == 1, recursive=false) {
        Some(packet) => packet
        None => query.error(5, recursive=false) // REFUSED outside the test zone
      }
  }
  guard reply.length() <= size_cap else { return -1 }
  ignore(write_frame(output, reply, reply.length().to_uint64()))
  reply.length()
}
