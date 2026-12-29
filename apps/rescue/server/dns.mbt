///|
#borrow(src)
extern "C" fn write_frame(dst : Frame, src : Bytes, n : UInt64) -> Frame = "frame_out"

///|
/// The recovery name exists only for the current firmware session.
let dns_records : Ref[Array[@dns.Record]?] = Ref(None)

///|
fn dns_start() -> Int32 {
  guard dns_records.val is None &&
    @dns.Record::new("rescue.test", A(RESCUE_ADDRESS), ttl=0U) is Some(record) else {
    return -1
  }
  dns_records.val = Some([record])
  0
}

///|
fn dns_stop() -> Int32 {
  dns_records.val = None
  0
}

///|
/// Reject oversized frames before
/// waiting for a body. The parser silently consumes short nonempty ones.
fn dns_tcp_length(high : Int32, low : Int32, available : Int32) -> Int32 {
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
fn dns_tcp_poll(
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
fn dns_answer(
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

///|
extern "C" fn bind_dns() -> Int32 = "start_dns"

///|
extern "C" fn unbind_dns() -> Unit = "stop_dns"

///|
extern "C" fn take_datagram() -> Int32 = "take_datagram"

///|
extern "C" fn dns_input(index : Int32) -> Frame = "dns_input"

///|
extern "C" fn dns_output() -> Frame = "dns_output"

///|
extern "C" fn reply_datagram(size : Int32) -> Unit = "reply_datagram"

///|
#borrow(state)
extern "C" fn dns_snapshot(
  index : Int32,
  now : UInt32,
  state : FixedArray[UInt32],
) -> Bool = "dns_snapshot"

///|
extern "C" fn dns_frames(index : Int32) -> Frame = "dns_frames"

///|
// The snapshot bounds the copy. No input or callback between snapshot and copy.
let frames : FixedArray[Byte] = FixedArray::make(2 + @dns.MAX_UDP + 1460, 0)

///|
extern "C" fn dns_complete(index : Int32, length : Int32, now : UInt32) -> Unit = "dns_complete"

///|
extern "C" fn dns_close(index : Int32, reason : Int32) -> Unit = "dns_close"

///|
extern "C" fn reply_tcp(
  index : Int32,
  now : UInt32,
  size : Int32,
  n : Int32,
) -> Unit = "reply_tcp"

///|
let dns_state : FixedArray[UInt32] = FixedArray::make(6, 0U)

///|
fn query_length(offset : Int32, available : Int32) -> Int32 {
  dns_tcp_length(
    frames[offset].to_int(),
    frames[offset + 1].to_int(),
    available,
  )
}

///|
/// Frame new bytes before another lwIP input. A partial tail keeps its
/// first-byte deadline even behind complete queries.
fn frame_queries() -> Unit {
  let n = take_datagram()
  if n >= 0 {
    reply_datagram(dns_answer(dns_input(-1), n, 0, dns_output(), 512))
  }
  let now = now_ms()
  for i in 0..<2 {
    guard dns_snapshot(i, now, dns_state) else { continue }
    let received = dns_state[2].reinterpret_as_int()
    let mut offset = dns_state[3].reinterpret_as_int()
    guard offset + 2 <= received else { continue }
    guard received <= frames.length() else {
      dns_close(i, -2)
      continue
    }
    ignore(read_frame(frames, dns_frames(i), received.to_uint64()))
    let start = offset
    while offset + 2 <= received {
      let size = query_length(offset, received - offset)
      if size < 0 {
        dns_close(i, -2)
        offset = start
        break
      }
      if size == 0 {
        break
      }
      offset += 2 + size
    }
    if offset > start {
      dns_complete(i, offset, now)
    }
  }
}

///|
let next_dns : Ref[Int32] = Ref(0)

///|
/// Check both deadlines and submit at most one TCP reply per pass.
fn poll_dns() -> Unit {
  let now = now_ms()
  let s = dns_state
  let mut ready = -1
  let mut length = 0
  for n in 0..<2 {
    let i = (next_dns.val + n) % 2
    guard dns_snapshot(i, now, s) else { continue }
    let complete = s[3].reinterpret_as_int()
    match
      dns_tcp_poll(
        s[0],
        s[1],
        s[2].reinterpret_as_int(),
        complete,
        s[4].reinterpret_as_int(),
        s[5].reinterpret_as_int(),
      ) {
      -1 => dns_close(i, -1)
      2 => dns_close(i, 0)
      1 if ready < 0 => {
        ready = i
        ignore(read_frame(frames, dns_frames(i), 2UL))
        length = query_length(0, complete)
      }
      _ => ()
    }
  }
  if ready >= 0 {
    next_dns.val = (ready + 1) % 2
    reply_tcp(
      ready,
      now,
      length + 2,
      dns_answer(dns_input(ready), length, 1, dns_output(), 514),
    )
  }
}

///|
fn init {
  dns_profile.val = true
  install_pump.val = pump_network
  start_resolver.val = () => {
    if dns_start() == 0 && bind_dns() == 0 {
      1
    } else {
      ignore(dns_stop())
      console("DNS unavailable\r\n\u0000")
      0
    }
  }
  stop_resolver.val = () => {
    unbind_dns()
    ignore(dns_stop())
  }
  poll_resolver.val = poll_dns
  after_input.val = frame_queries
}
