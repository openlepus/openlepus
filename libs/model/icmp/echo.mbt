///|
/// The portable codec accepts a deliberately small echo payload. The I/O
/// adapter owns the destination, request identity, deadline and source check.
pub const MAX_PAYLOAD : Int32 = 64

///|
fn checksum(data : BytesView) -> UInt32 {
  @packet.sum_words(data, 0).reinterpret_as_uint() ^ 0xffffU
}

///|
/// Construct one IPv4 ICMP echo request. The caller must use the actual wire
/// identifier when matching a response: Linux ping sockets can choose their
/// own identifier. No clock, socket or random source is owned by this codec.
pub fn echo_request(
  identifier : UInt16,
  sequence : UInt16,
  payload : BytesView,
) -> Bytes? {
  guard payload.length() <= MAX_PAYLOAD else { return None }
  let id = identifier.to_uint()
  let seq = sequence.to_uint()
  let data : Array[Byte] = [
    8,
    0,
    0,
    0,
    (id >> 8).to_byte(),
    id.to_byte(),
    (seq >> 8).to_byte(),
    seq.to_byte(),
  ]
  for b in payload {
    data.push(b)
  }
  let sum = checksum(Bytes::from_array(data)[:])
  data[2] = (sum >> 8).to_byte()
  data[3] = sum.to_byte()
  Some(Bytes::from_array(data))
}

///|
/// Match an ICMP message after the adapter validates the peer and truncation.
/// Unrelated, malformed or damaged packets never count as a reply.
pub fn matches_echo_reply(
  packet : BytesView,
  identifier : UInt16,
  sequence : UInt16,
  payload : BytesView,
) -> Bool {
  guard payload.length() <= MAX_PAYLOAD &&
    packet.length() == 8 + payload.length() &&
    packet[0] == 0 &&
    packet[1] == 0 &&
    checksum(packet) == 0U else {
    return false
  }
  let id = (packet[4].to_uint() << 8) | packet[5].to_uint()
  let seq = (packet[6].to_uint() << 8) | packet[7].to_uint()
  id == identifier.to_uint() &&
  seq == sequence.to_uint() &&
  packet[8:].to_owned() == payload.to_owned()
}
