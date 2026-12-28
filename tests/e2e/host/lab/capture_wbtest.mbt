///|
test "network events expose fixed labels without packet contents" {
  fn frame(proto : Byte, body : Bytes) -> Bytes {
    join_bytes([
      Bytes::make(12, 0),
      b"\x08\x00\x45\x00",
      word(20 + body.length()),
      Bytes::make(5, 0),
      Bytes::from_array([proto]),
      Bytes::make(10, 0),
      body,
    ])
  }
  fn udp(src : Int32, dst : Int32, body : Bytes) -> Bytes {
    frame(
      17,
      join_bytes([word(src), word(dst), word(8 + body.length()), word(0), body]),
    )
  }
  let ack = join_bytes([
    Bytes::make(236, 0),
    b"\x63\x82\x53\x63\x35\x01\x05\xff",
  ])
  assert_eq(packet_event(udp(67, 68, ack)), Some("DHCP ACK"))
  let query = udp(12345, 53, b"private.example")
  assert_eq(packet_event(query), Some("DNS query"))
  assert_eq(packet_event(query[:42].to_owned()), None)
  assert_eq(
    packet_event(frame(1, b"\x03\x03\x00\x00\x00\x00\x00\x00")),
    Some("ICMP port unreachable"),
  )
  let tcp = join_bytes([
    word(443),
    word(12345),
    Bytes::make(8, 0),
    b"\x50\x12",
    Bytes::make(6, 0),
  ])
  assert_eq(packet_event(frame(6, tcp)), Some("TCP SYN-ACK from HTTPS"))
  let http_ports = []
  fn http(src : Int32, dst : Int32, flags : Byte, data : Bytes) -> String? {
    let segment = join_bytes([
      word(src),
      word(dst),
      Bytes::make(8, 0),
      Bytes::from_array([0x50, flags]),
      Bytes::make(6, 0),
      data,
    ])
    packet_event(frame(6, segment), http_ports~)
  }
  assert_eq(http(41000, 80, 2, b""), Some("TCP SYN to HTTP peer=0"))
  assert_eq(http(80, 41000, 16, b""), Some("TCP ACK from HTTP peer=0"))
  assert_eq(http(41000, 80, 4, b""), Some("TCP RST to HTTP peer=0"))
  assert_eq(http(80, 41000, 16, b"payload"), None)
  assert_eq(http(42000, 80, 2, b""), Some("TCP SYN to HTTP peer=1"))
}
