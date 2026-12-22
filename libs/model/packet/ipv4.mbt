///|
/// Read a network-order word. The caller must admit both bytes.
pub fn pair(data : BytesView, offset : Int32) -> Int32 {
  (data[offset].to_int() << 8) | data[offset + 1].to_int()
}

///|
/// Fold a one's-complement sum, padding an odd final byte on the right.
/// Supply a nonnegative initial sum from an even-length prefix. A 64-bit
/// accumulator covers every BytesView without wrapping on long inputs.
pub fn sum_words(data : BytesView, initial : Int32) -> Int32 {
  let mut sum = initial.to_int64()
  let mut offset = 0
  while offset + 1 < data.length() {
    sum += pair(data, offset).to_int64()
    offset += 2
  }
  if offset < data.length() {
    sum += (data[offset].to_int() << 8).to_int64()
  }
  while sum > 65535L {
    sum = (sum & 65535L) + (sum >> 16)
  }
  sum.to_int()
}

///|
/// Check one complete IPv4 UDP datagram, excluding link padding. Accept
/// DF and omitted UDP checksums. Callers own options and endpoint policy.
pub fn valid_udp4(ip : BytesView) -> Bool {
  guard ip.length() >= 28 && ip[0] >> 4 == 4 else { return false }
  let header = (ip[0].to_int() & 15) * 4
  guard header >= 20 &&
    header + 8 <= ip.length() &&
    pair(ip, 2) == ip.length() &&
    (pair(ip, 6) & 0xbfff) == 0 &&
    ip[8] != 0 &&
    ip[9] == 17 &&
    sum_words(ip[:header], 0) == 0xffff else {
    return false
  }
  let udp = ip[header:]
  pair(udp, 4) == udp.length() &&
  (
    pair(udp, 6) == 0 ||
    sum_words(udp, sum_words(ip[12:20], 17 + udp.length())) == 0xffff
  )
}
