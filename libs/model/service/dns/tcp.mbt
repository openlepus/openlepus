///|
/// Decode a DNS-over-TCP length before reading or reserving the body.
/// Linux requires a full DNS header. A bounded stream can instead consume
/// short, nonempty messages and let parse ignore them.
pub fn tcp_length(
  high : Byte,
  low : Byte,
  min~ : Int32 = 12,
  max~ : Int32 = MAX_PACKET,
) -> Int32? {
  let size = (high.to_int() << 8) | low.to_int()
  guard size > 0 && size >= min && size <= max else { return None }
  Some(size)
}

///|
/// The length is the message size, excluding the two prefix octets.
pub fn tcp_frame(packet : Bytes) -> Bytes? {
  let size = packet.length()
  guard size >= 12 && size <= MAX_PACKET else { return None }
  Some(Bytes::from_array([(size >> 8).to_byte(), size.to_byte()]) + packet)
}
