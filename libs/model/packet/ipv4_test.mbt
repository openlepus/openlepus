///|
test "network words, odd octet and carry beyond a 32-bit accumulator" {
  let data = b"\x00\x01\xf2\x03\xf4\xf5\xf6\xf7"
  assert_eq(@packet.pair(data[:], 1), 0x01f2)
  assert_eq(@packet.sum_words(data[:], 0), 0xddf2)
  assert_eq(@packet.sum_words(b"abc"[:], 0), 0xc462)
  assert_eq(@packet.sum_words(Bytes::make(131075, 255)[:], 1), 0xff01)
}

///|
test "odd UDP datagram with independent IPv4 and pseudo-header checksums" {
  let start = b"\x45\x00\x00\x1f\x00\x01"
  let addresses = b"\xc0\x00\x02\x01\xc6\x33\x64\x02"
  let udp = b"\x04\xd2\x00\x35\x00\x0b"
  let body = b"\x4a\x37abc"
  let ip = start + b"\x40\x00\x40\x11\x4e\x96" + addresses
  let packet = ip + udp + body
  assert_true(@packet.valid_udp4(packet[:]))
  for i in 0..<packet.length() {
    assert_false(@packet.valid_udp4(packet[:i]))
  }
  assert_true(@packet.valid_udp4((ip + udp + b"\x00\x00abd")[:]))
  assert_false(@packet.valid_udp4((ip + udp + b"\x4a\x37abd")[:]))
  assert_false(
    @packet.valid_udp4((ip + b"\x04\xd2\x00\x35\x00\x0a\x00\x00abc")[:]),
  )
  for
    flags in [
      b"\x20\x00\x40\x11\x6e\x96", b"\x00\x01\x40\x11\x8e\x95", b"\x80\x00\x40\x11\x0e\x96",
      b"\x40\x00\x40\x11\x4e\x97",
    ] {
    assert_false(
      @packet.valid_udp4((start + flags + addresses + udp + body)[:]),
    )
  }
}
