///|
pub fn join_bytes(parts : Array[Bytes]) -> Bytes {
  let buf = @buffer.Buffer()
  for bytes in parts {
    buf.write_bytesview(bytes)
  }
  buf.to_bytes()
}

///|
pub fn u16(raw : Bytes, offset : Int32) -> Int32 {
  raw[offset].to_int() * 256 + raw[offset + 1].to_int()
}

///|
pub fn word(value : Int32) -> Bytes {
  Bytes::from_array([(value >> 8).to_byte(), value.to_byte()])
}

///|
/// IPv4 and ICMP ones-complement checksum, including odd payloads.
pub fn checksum(data : Bytes) -> Bytes {
  let mut sum = 0
  for i in 0..<(data.length() / 2) {
    sum += u16(data, i * 2)
  }
  if data.length() % 2 == 1 {
    sum += data[data.length() - 1].to_int() * 256
  }
  while sum > 65535 {
    sum = (sum & 65535) + (sum >> 16)
  }
  word(65535 - sum)
}
