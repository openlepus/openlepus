///|
/// A complete IPv4 response for direct link delivery. The original request
/// and scope stay with the pending reply through storage and link checks.
pub struct Outbound {
  mac : Bytes
  ipv4 : Bytes
  priv pending : PendingReply
  priv reply : Reply
}

///|
pub fn PendingReply::encode(self : PendingReply, now : UInt64) -> Outbound? {
  guard self.at(now) is Some(reply) else { return None }
  let network = self.engine.pool.network
  let packet = encode(network, self.request, reply)
  guard packet.ipv4_reply(network.server_id) is Some(ipv4) else { return None }
  Some({ mac: packet.mac, ipv4, pending: self, reply, })
}

///|
/// A second clock sample after encoding can invalidate the lease duration
/// on the wire even when the original transaction still owns the address.
pub fn Outbound::current(self : Outbound, now : UInt64) -> Bool {
  self.pending.at(now) == Some(self.reply)
}

///|
/// Linux packet sockets and firmware SNP both need an IPv4 datagram
/// without resolving an unconfigured client through ARP.
pub fn Datagram::ipv4_reply(self : Datagram, server : UInt32) -> Bytes? {
  let size = self.payload.length()
  guard self.port == 68 && self.mac.length() == 6 && size >= 240 && size <= 1472 else {
    return None
  }
  let total = 28 + size
  // IPv4, five words, no fragments, TTL 64, UDP. The checksum word
  // starts at zero and covers only the IPv4 header.
  let header : FixedArray[UInt16] = [
    0x4500,
    total.to_uint16(),
    0,
    0x4000,
    0x4011,
    0,
    (server >> 16).to_uint16(),
    server.to_uint16(),
    (self.address >> 16).to_uint16(),
    self.address.to_uint16(),
  ]
  let mut sum = 0U
  for word in header {
    sum += word.to_uint()
  }
  while sum > 0xffffU {
    sum = (sum & 0xffffU) + (sum >> 16)
  }
  header[5] = (sum ^ 0xffffU).to_uint16()
  let data = @buffer.Buffer(capacity=total)
  for word in header {
    data.write_uint16_be(word)
  }
  data.write_uint16_be(67)
  data.write_uint16_be(self.port.to_uint16())
  data.write_uint16_be((8 + size).to_uint16())
  data.write_uint16_be(0) // No optional UDP checksum on IPv4.
  data.write_bytesview(self.payload)
  Some(data.to_bytes())
}
