///|
fn client_reply_fixture(
  options : Bytes,
  file~ : Bytes = b"",
  sname~ : Bytes = b"",
) -> Bytes {
  let header : FixedArray[Byte] = FixedArray::make(240, 0)
  header[0] = 2
  header[1] = 1
  header[2] = 6
  header[4] = 0x89
  header[5] = 0xab
  header[6] = 0xcd
  header[7] = 0xef
  header[16] = 192
  header[18] = 2
  header[19] = 40
  header[28] = 2
  header[33] = 7
  header[236] = 99
  header[237] = 130
  header[238] = 83
  header[239] = 99
  for i, byte in file {
    header[108 + i] = byte
  }
  for i, byte in sname {
    header[44 + i] = byte
  }
  Bytes::from_array(header) + options
}

///|
test "client reply retains unsigned timers and all configured sources" {
  let data = client_reply_fixture(
    b"\x35\x01\x05\x36\x04\xc0\x00\x02\x01\x01\x04\xff\xff\xff\x00\x03\x04\xc0\x00\x02\x01\x06\x08\xcb\x00\x71\x35\xcb\x00\x71\x36\x2a\x04\xc0\x00\x02\x7b\x33\x04\xff\xff\xff\xff\x3a\x04\x00\x00\x00\x1e\x3b\x04\x00\x00\x00\x34\x3d\x07\x01\x02\x00\x00\x00\x00\x07\xff",
  )
  guard @dhcp.parse_client_reply(data[:]) is Some(reply) else { fail("reply") }
  assert_eq(reply.kind, @dhcp.Ack)
  assert_eq(reply.xid, 0x89abcdefU)
  assert_eq(reply.chaddr, b"\x02\x00\x00\x00\x00\x07")
  assert_eq(reply.client_id, Some(b"\x01\x02\x00\x00\x00\x00\x07"))
  assert_eq(reply.server_id, 0xc0000201U)
  assert_eq(reply.address, 0xc0000228U)
  assert_eq(reply.mask, Some(0xffffff00U))
  assert_eq(reply.routers, Some([0xc0000201U]))
  assert_eq(reply.resolvers, Some([0xcb007135U, 0xcb007136U]))
  assert_eq(reply.ntp, Some([0xc000027bU]))
  assert_eq(reply.lease_seconds, Some(0xffffffffU))
  assert_eq(reply.renewal_seconds, Some(30U))
  assert_eq(reply.rebinding_seconds, Some(52U))
}

///|
test "client reply assembles overloaded option fragments in wire order" {
  let data = client_reply_fixture(
    b"\x35\x01\x02\x36\x04\xc0\x00\x02\x01\x34\x01\x03\x03\x01\xc0\xff",
    file=b"\x03\x01\x00\xff",
    sname=b"\x03\x02\x02\x01\xff",
  )
  guard @dhcp.parse_client_reply(data[:]) is Some(reply) else { fail("reply") }
  assert_eq(reply.kind, @dhcp.Offer)
  assert_eq(reply.routers, Some([0xc0000201U]))
}

///|
test "client reply rejects missing, conflicting, malformed and oversized fields" {
  let required = b"\x35\x01\x05\x36\x04\xc0\x00\x02\x01"
  for
    options in [
      required, // no END
      required + b"\x35\x01\x06\xff", // conflicting message types
      required + b"\x33\x03\x00\x00\x01\xff", // short lease
      required + b"\x06\x03\xc0\x00\x02\xff", // incomplete address list
      required + b"\x3d\x01\x01\xff", // incomplete client identifier
      required + b"\x34\x01\x04\xff", // invalid overload selector
      b"\x35\x01\x05\xff", // no server identifier
    ] {
    let data = client_reply_fixture(options)
    assert_true(@dhcp.parse_client_reply(data[:]) is None)
  }
  let nested = client_reply_fixture(
    required + b"\x34\x01\x01\xff",
    file=b"\x34\x01\x01\xff",
  )
  assert_true(@dhcp.parse_client_reply(nested[:]) is None)
  let data = client_reply_fixture(required + b"\xff") + Bytes::make(1472, 0)
  assert_true(@dhcp.parse_client_reply(data[:]) is None)
}
