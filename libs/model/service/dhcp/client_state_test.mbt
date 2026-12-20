///|
fn client_test_reply() -> @dhcp.ClientReply {
  let packet = client_reply_fixture(b"\x35\x01\x02\x36\x04\xc0\x00\x02\x01\xff")
  @dhcp.parse_client_reply(packet[:]).unwrap()
}

///|
test "client selects, waits for actual send and applies the whole grant" {
  let mac = b"\x02\x00\x00\x00\x00\x07"
  let client = @dhcp.ClientMachine::start(mac, 0x89abcdefU, 1000UL).unwrap()
  let offer = client_test_reply()
  assert_eq(
    client.outbound(),
    @dhcp.ClientSend(0x89abcdefU, @dhcp.ClientDiscover, None),
  )
  assert_eq(client.receive({ ..offer, xid: 7U, }, 1001UL), @dhcp.ClientIdle)
  assert_eq(
    client.receive(offer, 1002UL),
    @dhcp.ClientSend(
      0x89abcdefU,
      @dhcp.ClientSelecting(offer.address, offer.server_id),
      None,
    ),
  )
  let ack = { ..offer, kind: Ack, lease_seconds: Some(8U), }
  assert_eq(client.receive(ack, 1003UL), @dhcp.ClientIdle)
  assert_true(client.sent(1100UL))
  assert_true(client.sent(1200UL))
  assert_eq(client.receive({ ..ack, address: 0U, }, 1300UL), @dhcp.ClientIdle)
  guard client.receive(ack, 1301UL) is @dhcp.ClientApply(grant) else {
    fail("grant")
  }
  assert_eq(grant.address, offer.address)
  assert_eq(grant.deadlines.expires_at, Some(9100UL))
  assert_eq(client.outbound(), @dhcp.ClientIdle)
  assert_eq(client.applied(true, 1400UL), @dhcp.ClientIdle)
  assert_eq(client.tick(5099UL, 9U), @dhcp.ClientIdle)
  assert_eq(
    client.tick(5100UL, 9U),
    @dhcp.ClientSend(
      9U,
      @dhcp.ClientRenew(offer.address),
      Some(offer.server_id),
    ),
  )
  assert_true(client.sent(5101UL))
  assert_eq(
    client.tick(8100UL, 10U),
    @dhcp.ClientSend(9U, @dhcp.ClientRebind(offer.address), None),
  )
  let rebound = { ..ack, xid: 9U, address: 0U, server_id: 0xc0000202U, }
  assert_eq(client.receive(rebound, 8100UL), @dhcp.ClientIdle)
  assert_true(client.sent(8101UL))
  guard client.receive(rebound, 8200UL) is @dhcp.ClientApply(next) else {
    fail("rebind")
  }
  assert_eq(next.deadlines.expires_at, Some(16101UL))
  assert_eq(client.applied(true, 8201UL), @dhcp.ClientIdle)
  assert_eq(client.tick(16101UL, 11U), @dhcp.ClientWithdraw)
  assert_eq(client.outbound(), @dhcp.ClientIdle)
}

///|
test "client rejects invalid server and expires or withdraws on NAK" {
  let mac = b"\x02\x00\x00\x00\x00\x07"
  let offer = client_test_reply()
  let client = @dhcp.ClientMachine::start(mac, offer.xid, 0UL).unwrap()
  ignore(client.receive(offer, 1UL))
  assert_true(client.sent(2UL))
  let ack = { ..offer, kind: Ack, lease_seconds: Some(8U), }
  assert_eq(client.receive({ ..ack, server_id: 2U, }, 3UL), @dhcp.ClientIdle)
  guard client.receive(ack, 4UL) is @dhcp.ClientApply(_) else { fail("grant") }
  assert_eq(client.applied(true, 5UL), @dhcp.ClientIdle)
  assert_eq(
    client.tick(4002UL, 42U),
    @dhcp.ClientSend(
      42U,
      @dhcp.ClientRenew(offer.address),
      Some(offer.server_id),
    ),
  )
  assert_true(client.sent(4003UL))
  let nak = { ..ack, xid: 42U, kind: Nak, }
  assert_eq(client.receive({ ..nak, server_id: 2U, }, 4004UL), @dhcp.ClientIdle)
  assert_eq(client.receive(nak, 4005UL), @dhcp.ClientWithdraw)
  assert_eq(client.outbound(), @dhcp.ClientIdle)
}

///|
test "client rejects failed or expired application" {
  let offer = client_test_reply()
  for success in [true, false] {
    let client = @dhcp.ClientMachine::start(offer.chaddr, offer.xid, 0UL).unwrap()
    ignore(client.receive(offer, 1UL))
    assert_true(client.sent(2UL))
    let ack = { ..offer, kind: Ack, lease_seconds: Some(1U), }
    guard client.receive(ack, 3UL) is @dhcp.ClientApply(_) else {
      fail("grant")
    }
    assert_eq(
      client.applied(success, if success { 1002UL } else { 4UL }),
      @dhcp.ClientWithdraw,
    )
  }
}
