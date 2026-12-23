///|
test "client wire phases carry the right fields and stable identifier" {
  let mac = b"\x02\x11\x22\x33\x44\x55"
  let id = b"\x01\x02\x11\x22\x33\x44\x55"
  let address = 0xc0000264U
  let server = 0xc0000201U
  for
    (phase, kind, ciaddr, broadcast, requested, server_id) in [
      (@dhcp.ClientDiscover, @dhcp.Discover, 0U, true, None, None),
      (
        @dhcp.ClientSelecting(address, server),
        @dhcp.Request,
        0U,
        true,
        Some(address),
        Some(server),
      ),
      (@dhcp.ClientRenew(address), @dhcp.Request, address, false, None, None),
      (@dhcp.ClientRebind(address), @dhcp.Request, address, true, None, None),
    ] {
    let packet = @dhcp.encode_client(mac, 0x89abcdefU, phase).unwrap()
    assert_eq(packet.length(), 300)
    let datagram = @dhcp.initial_client_ipv4(mac, 0x89abcdefU, phase)
    if ciaddr == 0U {
      let ip = datagram.unwrap()
      // Independent header vector: 0.0.0.0:68 to 255.255.255.255:67.
      assert_eq(
        @hex.encode(ip[:28]),
        "4500014800004000401139a600000000ffffffff0044004301340000",
      )
      assert_eq(ip[28:].to_owned(), packet)
    } else {
      assert_eq(datagram, None)
    }
    assert_eq(packet[:8].to_owned(), b"\x01\x01\x06\x00\x89\xab\xcd\xef")
    let request = @dhcp.parse(packet[:]).unwrap()
    assert_eq(request.kind, kind)
    assert_eq(request.xid, 0x89abcdefU)
    assert_eq(request.chaddr, mac)
    assert_eq(request.client_id, Some(id))
    assert_eq(request.ciaddr, ciaddr)
    assert_eq(request.broadcast, broadcast)
    assert_eq(request.requested, requested)
    assert_eq(request.server_id, server_id)
    assert_eq(request.parameters, Some(b"\x01\x03\x06\x2a\x3a\x3b"))
  }
}

///|
test "client wire rejects invalid identity and unspecified lease addresses" {
  let mac = b"\x02\x11\x22\x33\x44\x55"
  assert_true(
    @dhcp.encode_client(b"\x00\x00\x00\x00\x00\x00", 1U, @dhcp.ClientDiscover)
    is None,
  )
  assert_true(
    @dhcp.encode_client(b"\x01\x11\x22\x33\x44\x55", 1U, @dhcp.ClientDiscover)
    is None,
  )
  assert_true(
    @dhcp.encode_client(mac, 1U, @dhcp.ClientSelecting(0U, 1U)) is None,
  )
  assert_true(
    @dhcp.encode_client(mac, 1U, @dhcp.ClientSelecting(1U, 0U)) is None,
  )
  assert_true(@dhcp.encode_client(mac, 1U, @dhcp.ClientRenew(0U)) is None)
  assert_true(@dhcp.encode_client(mac, 1U, @dhcp.ClientRebind(0U)) is None)
}
