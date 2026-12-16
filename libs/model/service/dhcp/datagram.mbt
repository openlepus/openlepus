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
