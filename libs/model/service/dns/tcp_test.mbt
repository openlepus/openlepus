///|
test "DNS stream limits are checked before a body read" {
  assert_eq(@dns.tcp_length(0, 0, min=1), None)
  assert_eq(@dns.tcp_length(0, 11), None)
  assert_eq(@dns.tcp_length(0, 12), Some(12))
  assert_eq(@dns.tcp_length(0, 11, min=1, max=@dns.MAX_UDP), Some(11))
  assert_eq(@dns.tcp_length(4, 208, min=1, max=@dns.MAX_UDP), Some(1232))
  assert_eq(@dns.tcp_length(4, 209, min=1, max=@dns.MAX_UDP), None)
  assert_eq(@dns.tcp_length(4, 209), Some(1233))
}

///|
test "DNS TCP frames preserve both length bytes and never wrap" {
  for size in [12, 255, 256, 1232, 65535] {
    let packet = Bytes::make(size, 0x42)
    let framed = @dns.tcp_frame(packet).unwrap()
    assert_eq(@dns.tcp_length(framed[0], framed[1]), Some(size))
    assert_true(framed[2:].equal_to_bytes(packet))
  }
  assert_eq(@dns.tcp_frame(Bytes::make(11, 0)), None)
  assert_eq(@dns.tcp_frame(Bytes::make(65536, 0)), None)
}
