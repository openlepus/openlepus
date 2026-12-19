///|
test "empty echo request has the expected network-order checksum" {
  assert_eq(
    @icmp.echo_request(1, 1, b""[:]),
    Some(b"\x08\x00\xf7\xfd\x00\x01\x00\x01"),
  )
}

///|
test "reply requires valid checksum, identity, sequence and payload" {
  let reply = b"\x00\x00\xff\xfd\x00\x01\x00\x01"
  assert_true(@icmp.matches_echo_reply(reply[:], 1, 1, b""[:]))
  assert_false(@icmp.matches_echo_reply(reply[:], 2, 1, b""[:]))
  assert_false(@icmp.matches_echo_reply(reply[:], 1, 2, b""[:]))
  assert_false(@icmp.matches_echo_reply(reply[:], 1, 1, b"x"[:]))
  assert_false(
    @icmp.matches_echo_reply(
      b"\x00\x00\xff\xfc\x00\x01\x00\x01"[:],
      1,
      1,
      b""[:],
    ),
  )
  assert_false(@icmp.matches_echo_reply(b"\x00"[:], 1, 1, b""[:]))
}

///|
test "payload length is bounded" {
  let large = Bytes::make(65, 1)
  assert_true(@icmp.echo_request(0, 0, large[:]) is None)
  assert_false(@icmp.matches_echo_reply(b""[:], 0, 0, large[:]))
}

///|
test "odd payload uses a padded final byte and is matched exactly" {
  assert_eq(
    @icmp.echo_request(1, 2, b"abc"[:]),
    Some(b"\x08\x00\x33\x9a\x00\x01\x00\x02abc"),
  )
  let reply = b"\x00\x00\x3b\x9a\x00\x01\x00\x02abc"
  assert_true(@icmp.matches_echo_reply(reply[:], 1, 2, b"abc"[:]))
  assert_false(@icmp.matches_echo_reply(reply[:], 1, 2, b"abd"[:]))
  assert_false(@icmp.matches_echo_reply(reply[:], 1, 2, b"ab"[:]))
  assert_true(@icmp.echo_request(1, 2, Bytes::make(64, 1)[:]) is Some(_))
}
