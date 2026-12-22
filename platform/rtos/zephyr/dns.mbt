///|
fn net16(n : Int32) -> Bytes {
  Bytes::from_array([(n >> 8).to_byte(), n.to_byte()])
}

///|
/// One directly attached /24. Accept only complete, unfragmented IPv4
/// datagrams without IP options, addressed to our own unicast endpoint.
fn dns_answer(frame : Bytes, services : Services) -> Bytes? {
  fn field(i : Int32) -> Int32 {
    @packet.pair(frame[:], i)
  }
  let size = field(16)
  let port = field(34)
  let address = services.config.bytes(services.active)
  guard frame[14] == 0x45 &&
    size >= 40 &&
    size <= frame.length() - 14 &&
    services.config.on_link(frame) &&
    frame[29] > 0 &&
    frame[29] != services.active.to_byte() &&
    frame[29] < 255 &&
    frame[30:34].equal_to_bytes(address) &&
    port != 0 &&
    @packet.valid_udp4(frame[14:14 + size]) else {
    return None
  }
  let addresses = @packet.sum_words(frame[26:34], 0)
  let pseudo = addresses + 17
  let records = [
    @dns.Record::new(
      services.config.name + ".test",
      A(services.config.ip(services.active)),
      ttl=30U,
    ).unwrap(),
  ]
  guard @dns.local_reply(frame[42:14 + size], records[:], tcp=false)
    is Some(answer) &&
    answer.length() <= 1472 else {
    return None
  }
  let client = Bytes::makei(4, i => frame[26 + i])
  let length = 8 + answer.length()
  let header = b"\x45\x00" + net16(20 + length) + b"\x00\x00\x40\x00\x40\x11"
  let endpoints = address + client
  let ip_check = 65535 - @packet.sum_words(header[:], addresses)
  let udp = net16(53) + net16(port) + net16(length)
  let check = 65535 -
    @packet.sum_words(answer[:], @packet.sum_words(udp[:], pseudo + length))
  let dst = Bytes::makei(6, i => frame[6 + i])
  Some(
    dst +
    server_mac +
    b"\x08\x00" +
    header +
    net16(ip_check) +
    endpoints +
    udp +
    net16(if check == 0 { 65535 } else { check }) +
    answer +
    Bytes::make((18 - answer.length()).max(0), 0),
  )
}
