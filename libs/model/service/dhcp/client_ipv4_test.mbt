///|
test "client accepts broadcast and unconfigured unicast IPv4 replies" {
  let payload = client_reply_fixture(
    b"\x35\x01\x02\x36\x04\xc0\x00\x02\x01\xff",
  )
  let packet : @dhcp.Datagram = {
    mac: b"\x02\x00\x00\x00\x00\x07",
    address: 0xc0000228U,
    port: 68,
    payload,
  }
  let unicast = packet.ipv4_reply(0xc0000201U).unwrap()
  assert_eq(
    @dhcp.parse_client_ipv4(unicast[:]),
    @dhcp.parse_client_reply(payload[:]),
  )
  // Independent pseudo-header checksum for this source, destination and
  // payload. IPv4 permits a zero checksum, but a supplied one must match.
  let with_checksum = unicast.to_fixedarray()
  with_checksum[26] = 0x60
  with_checksum[27] = 0x8f
  let checked = Bytes::from_array(with_checksum[:])
  assert_eq(
    @dhcp.parse_client_ipv4(checked[:]),
    @dhcp.parse_client_reply(payload[:]),
  )
  with_checksum[30] = with_checksum[30] ^ 1
  assert_true(
    @dhcp.parse_client_ipv4(Bytes::from_array(with_checksum[:])[:]) is None,
  )
  let broadcast = { ..packet, address: 0xffffffffU, }
    .ipv4_reply(0xc0000201U)
    .unwrap()
  assert_eq(
    @dhcp.parse_client_ipv4(broadcast[:]),
    @dhcp.parse_client_reply(payload[:]),
  )
  let foreign = { ..packet, address: 0xc0000229U, }
    .ipv4_reply(0xc0000201U)
    .unwrap()
  assert_true(@dhcp.parse_client_ipv4(foreign[:]) is None)
  assert_true(
    @dhcp.parse_client_ipv4(foreign[:], current=Some(0xc0000229U)) is Some(_),
  )
  for i in 0..<unicast.length() {
    assert_true(@dhcp.parse_client_ipv4(unicast[:i]) is None)
  }
  for offset in [0, 2, 6, 8, 9, 10, 16, 20, 22, 24] {
    let bad = unicast.to_fixedarray()
    bad[offset] = bad[offset] ^ 1
    assert_true(@dhcp.parse_client_ipv4(Bytes::from_array(bad[:])[:]) is None)
  }
  assert_true(
    @dhcp.parse_client_ipv4((unicast + Bytes::make(1500, 0))[:]) is None,
  )
}
