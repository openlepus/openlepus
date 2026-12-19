///|
/// Decode one IPv4 datagram received from the selected WAN link. This also
/// accepts a DHCP reply unicast to an address Linux has not installed yet.
/// The link adapter must bind the packet socket to the intended interface.
pub fn parse_client_ipv4(
  data : BytesView,
  current~ : UInt32? = None,
) -> ClientReply? {
  guard data.length() is (268..<=1500) else { return None }
  let header = (data[0].to_int() & 15) * 4
  let size = pair(data, 2)
  guard data[0] >> 4 == 4 &&
    header >= 20 &&
    header + 8 + 240 <= size &&
    size <= data.length() &&
    (pair(data, 6) & 0xbfff) == 0 &&
    data[8] != 0 &&
    data[9] == 17 &&
    sum_words(data[:header], 0) == 0xffff else {
    return None
  }
  let udp = data[header:size]
  guard pair(udp, 0) == 67 && pair(udp, 2) == 68 && pair(udp, 4) == udp.length() else {
    return None
  }
  if pair(udp, 6) != 0 {
    let pseudo = sum_words(data[12:20], 17 + udp.length())
    guard sum_words(udp, pseudo) == 0xffff else { return None }
  }
  guard parse_client_reply(udp[8:]) is Some(reply) else { return None }
  let destination = word(data[16], data[17], data[18], data[19])
  guard destination == 0xffffffffU ||
    (reply.address != 0U && destination == reply.address) ||
    (current is Some(address) && address != 0U && destination == address) else {
    return None
  }
  Some(reply)
}
