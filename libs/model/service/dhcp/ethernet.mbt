///|
fn pair(data : BytesView, offset : Int32) -> Int32 {
  (data[offset].to_int() << 8) | data[offset + 1].to_int()
}

///|
/// UDP checksums include the pseudo-header. A final odd byte occupies
/// the high octet of the last word. All sums fit in 32 bits at this MTU.
fn sum_words(data : BytesView, initial : Int32) -> Int32 {
  let mut sum = initial
  let mut offset = 0
  while offset + 1 < data.length() {
    sum += pair(data, offset)
    offset += 2
  }
  if offset < data.length() {
    sum += data[offset].to_int() << 8
  }
  while sum > 0xffff {
    sum = (sum & 0xffff) + (sum >> 16)
  }
  sum
}

///|
/// Firmware has no UDP socket. Validate a complete, directly attached
/// Ethernet II datagram before passing it to the same engine as Linux.
/// Ignore padding after the IP payload. Never retain the caller's frame.
fn Engine::parse_frame(
  self : Engine,
  device : Bytes,
  frame : BytesView,
) -> Request? {
  guard frame.length() is (282..<=1514) &&
    device.length() == 6 &&
    (
      frame[:6].equal_to_bytes(device) ||
      frame[:6].equal_to_bytes(b"\xff\xff\xff\xff\xff\xff")
    ) &&
    pair(frame, 12) == 0x0800 else {
    return None
  }
  let ip = frame[14:]
  let header = (ip[0].to_int() & 15) * 4
  let size = pair(ip, 2)
  let network = self.pool.network
  let destination = word(ip[16], ip[17], ip[18], ip[19])
  guard ip[0] >> 4 == 4 &&
    header >= 20 &&
    header + 8 + 240 <= size &&
    size <= ip.length() &&
    (pair(ip, 6) & 0xbfff) == 0 &&
    ip[8] != 0 &&
    ip[9] == 17 &&
    (destination == network.server_id || destination == 0xffffffffU) &&
    sum_words(ip[:header], 0) == 0xffff else {
    return None
  }
  let udp = ip[header:size]
  guard pair(udp, 0) == 68 && pair(udp, 2) == 67 && pair(udp, 4) == udp.length() else {
    return None
  }
  if pair(udp, 6) != 0 {
    let pseudo = sum_words(ip[12:20], 17 + udp.length())
    guard sum_words(udp, pseudo) == 0xffff else { return None }
  }
  guard parse(udp[8:]) is Some(request) &&
    frame[6:12].equal_to_bytes(request.chaddr) &&
    word(ip[12], ip[13], ip[14], ip[15]) == request.ciaddr else {
    return None
  }
  Some(request)
}

///|
/// Process a frame with the same address checks as begin on Linux.
pub fn Engine::begin_ethernet(
  self : Engine,
  now : UInt64,
  device : Bytes,
  frame : BytesView,
) -> Action {
  guard self.parse_frame(device, frame) is Some(request) else {
    return Done(None)
  }
  self.begin(now, request)
}

///|
pub fn PendingReply::ethernet(
  self : PendingReply,
  now : UInt64,
  device : Bytes,
) -> Bytes? {
  guard device.length() == 6 && self.at(now) is Some(reply) else { return None }
  let network = self.engine.pool.network
  let packet = encode(network, self.request, reply)
  guard packet.ipv4_reply(network.server_id) is Some(data) else { return None }
  Some(packet.mac + device + b"\x08\x00" + data)
}

///|
/// Synchronous frame processing without link checks, like receive.
pub fn Engine::ethernet(
  self : Engine,
  now : UInt64,
  device : Bytes,
  frame : BytesView,
) -> Bytes? {
  guard self.parse_frame(device, frame) is Some(request) &&
    self.prepare(now, request) is Some(reply) else {
    return None
  }
  reply.ethernet(now, device)
}
