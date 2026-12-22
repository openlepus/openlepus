///|
using @packet {pair}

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
  guard header + 8 + 240 <= size &&
    size <= ip.length() &&
    (destination == network.server_id || destination == 0xffffffffU) &&
    @packet.valid_udp4(ip[:size]) else {
    return None
  }
  let udp = ip[header:size]
  guard pair(udp, 0) == 68 && pair(udp, 2) == 67 else { return None }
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
  guard device.length() == 6 && self.encode(now) is Some(packet) else {
    return None
  }
  Some(packet.mac + device + b"\x08\x00" + packet.ipv4)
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
