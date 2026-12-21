///|
let pool : @dhcp.Pool = {
  network: wire_network,
  first: 0xc0000264U,
  last: 0xc0000267U,
  lease_seconds: 3600U,
}

///|
fn engine(capacity~ : Int32 = 8) -> @dhcp.Engine {
  @dhcp.Engine::start(@dhcp.Store::new(Lan, capacity).unwrap(), pool, 0UL).unwrap()
}

///|
fn discover(index : Byte) -> @dhcp.Request {
  {
    kind: Discover,
    chaddr: Bytes::from_array([2, 0, 0, 0, 0, index]),
    client_id: None,
    xid: index.to_uint(),
    ciaddr: 0U,
    broadcast: false,
    server_id: None,
    requested: None,
    hostname: None,
    lease_seconds: None,
    parameters: None,
  }
}

///|
fn selecting(req : @dhcp.Request, address : UInt32) -> @dhcp.Request {
  {
    ..req,
    kind: Request,
    server_id: Some(pool.network.server_id),
    requested: Some(address),
  }
}

///|
fn bind(
  server : @dhcp.Engine,
  req : @dhcp.Request,
  now : UInt64,
) -> UInt32 raise {
  let proposal = server.receive(now, req).unwrap()
  assert_eq(proposal.kind, Offer)
  let ack = server.receive(now, selecting(req, proposal.yiaddr)).unwrap()
  assert_eq(ack, { ..proposal, kind: Ack, })
  ack.yiaddr
}

///|
test "wire requests negotiate a short lease and retransmissions keep the deadline" {
  let server = engine()
  let first = wire_packet(
    b"\x35\x01\x01\x33\x04\x00\x00\x00\x01\x3d\x02\x00a\x0c\x04peer\xff",
  )
  let req = @dhcp.parse(first[:]).unwrap()
  let offer = server.receive(10UL, req).unwrap()
  assert_eq(offer, { ..wire_offer, lease_seconds: Some(8U), })
  let pending = server.snapshot().unwrap()
  assert_eq(pending.counts.offered, 1)
  assert_eq(server.receive(11UL, req), Some(offer))
  assert_eq(server.snapshot(), Some(pending))
  let second = wire_packet(
    b"\x35\x01\x03\x3d\x01\x00\x32\x04\xc0\x00\x02\x64\x3d\x01a" +
    b"\x36\x04\xc0\x00\x02\x01\xff",
  )
  let select = @dhcp.parse(second[:]).unwrap()
  let ack = server.receive(12UL, select).unwrap()
  assert_eq(ack, { ..offer, kind: Ack, })
  let out = @dhcp.encode(pool.network, select, ack)
  assert_true(
    out.payload[249:].has_prefix(b"\x3d\x02\x00a\x33\x04\x00\x00\x00\x08"[:]),
  )
  let active = server.snapshot().unwrap()
  assert_eq(active.leases[0].hostname, Some(b"peer"))
  assert_eq(active.leases[0].expires_at, 20UL)
  assert_eq(server.receive(13UL, req).unwrap().lease_seconds, Some(7U))
  assert_eq(server.receive(13UL, select).unwrap().lease_seconds, Some(7U))
  assert_eq(server.snapshot(), Some(active))
  assert_false(server.tick(19UL))
  assert_true(server.tick(20UL))
  assert_eq(server.snapshot().unwrap().counts.bound, 0)
  assert_eq(server.receive(20UL, select).unwrap().kind, Nak)
  assert_eq(bind(server, discover(2), 20UL), pool.first)
}

///|
test "SELECTING checks the offer, client, transaction and server before changing state" {
  let server = engine(capacity=1)
  let a = discover(1)
  let b = discover(2)
  let req = selecting(a, pool.first)
  assert_eq(server.receive(0UL, req).unwrap().kind, Nak)
  assert_eq(server.receive(0UL, a), Some(wire_offer))
  let wrong_server = { ..req, server_id: Some(0xc0000202U), }
  assert_eq(server.receive(1UL, { ..wrong_server, xid: 3U, }), None)
  assert_eq(server.receive(1UL, b), None)
  for
    invalid in [
      selecting(b, pool.first),
      { ..req, xid: 3U, },
      selecting(a, pool.last),
    ] {
    assert_eq(server.receive(1UL, invalid).unwrap().kind, Nak)
  }
  assert_eq(server.receive(1UL, wrong_server), None)
  assert_eq(server.receive(1UL, req).unwrap().kind, Nak)
  assert_eq(server.receive(1UL, b), Some(wire_offer))
  assert_eq(server.receive(60UL, b), Some(wire_offer))
  assert_eq(server.receive(61UL, selecting(b, pool.first)).unwrap().kind, Nak)
  assert_eq(bind(server, a, 61UL), pool.first)
  // A new offer for the same client cannot evict a confirmed binding.
  assert_eq(
    server.receive(62UL, { ..a, xid: 7U, }),
    Some({ ..wire_offer, lease_seconds: Some(3599U), }),
  )
  assert_eq(server.receive(62UL, { ..wrong_server, xid: 7U, }), None)
  assert_eq(server.receive(62UL, b), None)
  assert_eq(server.snapshot().unwrap().counts.bound, 1)
}

///|
test "a new DISCOVER without option 51 keeps the original deadline through SELECTING" {
  let server = engine(capacity=1)
  let a = discover(1)
  let ip = bind(server, { ..a, lease_seconds: Some(8U), }, 0UL)
  let retry = { ..a, xid: 7U, }
  let select = selecting(retry, ip)
  assert_eq(server.receive(3UL, retry).unwrap().lease_seconds, Some(5U))
  assert_eq(server.receive(4UL, retry).unwrap().lease_seconds, Some(4U))
  assert_eq(server.receive(5UL, select).unwrap().lease_seconds, Some(3U))
  assert_eq(server.receive(6UL, select).unwrap().lease_seconds, Some(2U))
  assert_eq(server.snapshot().unwrap().leases[0].expires_at, 8UL)
  let last = { ..a, xid: 8U, }
  assert_eq(server.receive(7UL, last).unwrap().lease_seconds, Some(1U))
  assert_eq(bind(server, discover(2), 8UL), ip)
}

///|
test "delayed renewals and lost ACKs cannot shorten an outstanding grant" {
  let server = engine(capacity=1)
  let a = { ..discover(1), lease_seconds: Some(8U), }
  let ip = bind(server, a, 0UL)
  let short = { ..a, kind: Request, ciaddr: ip, xid: 11U, }
  let long = { ..short, xid: 12U, lease_seconds: Some(3600U), }
  assert_eq(server.receive(4UL, short).unwrap().lease_seconds, Some(8U))
  assert_eq(server.receive(8UL, long).unwrap().lease_seconds, Some(3600U))
  assert_eq(server.receive(9UL, short).unwrap().lease_seconds, Some(3599U))
  // The client may never see a fresh ACK for its request for a shorter lease.
  let fresh = { ..short, xid: 13U, }
  assert_eq(server.receive(10UL, fresh).unwrap().lease_seconds, Some(3598U))
  assert_eq(server.snapshot().unwrap().leases[0].expires_at, 3608UL)
  assert_eq(server.receive(18UL, discover(2)), None)
  assert_eq(server.receive(3607UL, discover(2)), None)
  assert_eq(bind(server, discover(2), 3608UL), ip)
}

///|
test "INIT-REBOOT, renewal and rebinding distinguish known clients from unknown clients" {
  let server = engine()
  let a = discover(1)
  let b = discover(2)
  let ip = bind(server, a, 0UL)
  let reboot = { ..a, kind: Request, requested: Some(ip), }
  let unknown = { ..reboot, chaddr: b.chaddr, }
  assert_eq(server.receive(10UL, unknown), None)
  assert_eq(
    server.receive(10UL, { ..unknown, requested: Some(0xc0000101U), }).unwrap().kind,
    Nak,
  )
  assert_eq(
    server.receive(10UL, { ..reboot, requested: Some(pool.last), }).unwrap().kind,
    Nak,
  )
  assert_eq(server.receive(10UL, reboot).unwrap().kind, Ack)
  let renew = { ..a, kind: Request, ciaddr: ip, }
  assert_eq(server.receive(1810UL, renew).unwrap().kind, Ack)
  assert_eq(server.receive(1811UL, renew).unwrap().lease_seconds, Some(3599U))
  assert_eq(server.snapshot().unwrap().leases[0].expires_at, 5410UL)
  // A client may keep the xid across renewal attempts and rebind at T2.
  let rebind = { ..renew, broadcast: true, hostname: Some(b"peer"), }
  assert_eq(server.receive(4960UL, rebind).unwrap().kind, Ack)
  let renewed = server.snapshot().unwrap()
  assert_eq(renewed.leases[0].expires_at, 8560UL)
  assert_eq(renewed.leases[0].hostname, Some(b"peer"))
  assert_eq(server.receive(8560UL, renew), None)
  assert_eq(server.receive(8560UL, reboot), None)
}

///|
test "use option 61 as opaque identity, with a distinct hardware fallback" {
  let server = engine()
  let base = discover(1)
  let legacy = bind(server, base, 0UL)
  let identified = { ..base, client_id: Some(base.chaddr), }
  let first = bind(server, identified, 1UL)
  let second = bind(
    server,
    { ..base, client_id: Some(b"\x01" + base.chaddr), },
    2UL,
  )
  let third = bind(
    server,
    {
      ..base,
      client_id: Some(b"\xff\x00\x00\x00\x01\x00\x03\x00\x01" + base.chaddr),
    },
    3UL,
  )
  assert_eq([legacy, first, second, third], [
    pool.first,
    pool.first + 1U,
    pool.first + 2U,
    pool.last,
  ])
  let moved = {
    ..identified,
    kind: Request,
    chaddr: discover(2).chaddr,
    ciaddr: first,
  }
  assert_eq(server.receive(4UL, moved).unwrap().kind, Ack)
  assert_eq(server.snapshot().unwrap().leases[1].chaddr, moved.chaddr)
  assert_eq(server.receive(5UL, { ..moved, client_id: None, }), None)
}

///|
test "RELEASE and DECLINE require the server and the client that holds the address" {
  let server = engine(capacity=1)
  let a = discover(1)
  let b = discover(2)
  let ip = bind(server, a, 0UL)
  let release = {
    ..a,
    kind: Release,
    ciaddr: ip,
    server_id: Some(pool.network.server_id),
  }
  let decline = { ..selecting(a, ip), kind: Decline, }
  let snapshot = server.snapshot()
  for req in [release, decline] {
    assert_eq(server.receive(1UL, { ..req, chaddr: b.chaddr, }), None)
    assert_eq(
      server.receive(1UL, { ..req, server_id: Some(0xc0000202U), }),
      None,
    )
    assert_eq(server.snapshot(), snapshot)
  }
  assert_eq(server.receive(2UL, release), None)
  assert_eq(bind(server, a, 2UL), ip)
  assert_eq(server.receive(3UL, decline), None)
  assert_eq(server.receive(4UL, release), None)
  assert_eq(server.receive(602UL, b), None)
  assert_eq(server.snapshot().unwrap().conflicts, [
    { address: ip, expires_at: 603UL, },
  ])
  assert_eq(bind(server, b, 603UL), ip)
  assert_eq(server.snapshot().unwrap().conflicts, [])
}

///|
test "INFORM and malformed requests leave allocation and deadlines untouched" {
  let server = engine()
  let a = discover(1)
  let before = server.snapshot()
  let inform = { ..a, kind: Inform, ciaddr: 0xc000020aU, }
  assert_eq(
    server.receive(1UL, inform),
    Some({ kind: Ack, yiaddr: 0U, lease_seconds: None, }),
  )
  for
    bad in [
      { ..inform, ciaddr: pool.network.server_id, },
      { ..inform, ciaddr: 0xc0000200U, },
      { ..inform, ciaddr: 0xc00002ffU, },
      { ..inform, ciaddr: 0xc000030aU, },
      { ..inform, lease_seconds: Some(1U), },
      { ..a, chaddr: b"", },
      { ..a, chaddr: Bytes::make(6, 0), },
      { ..a, chaddr: Bytes::make(6, 1), },
      { ..a, client_id: Some(b"\x01"), },
      { ..a, client_id: Some(Bytes::make(1473, 1)), },
      { ..a, hostname: Some(Bytes::make(256, 1)), },
      { ..a, kind: Request, },
      { ..selecting(a, pool.first), ciaddr: pool.first, },
    ] {
    assert_eq(server.receive(1UL, bad), None)
  }
  assert_eq(server.receive(0UL, a), None)
  assert_eq(server.receive(0xffffffffffffffffUL, a), None)
  assert_false(server.tick(0xffffffffffffffffUL))
  assert_eq(server.snapshot(), before)
  assert_eq(server.receive(1UL, a), Some(wire_offer))
}

///|
/// An outstanding longer offer can outlive its original lease. The
/// guard changes the edit path, never the advertised duration.
test "a new offer wins at the old deadline under both clock policies" {
  for guard_second in [false, true] {
    let store = @dhcp.Store::new(Lan, 1, guard_second~).unwrap()
    let server = @dhcp.Engine::start(store, pool, 0UL).unwrap()
    let short = { ..discover(1), lease_seconds: Some(8U), }
    let ip = bind(server, short, 0UL)
    let next = { ..short, xid: 27U, lease_seconds: Some(120U), }
    let offer = server.receive(7UL, next).unwrap()
    assert_eq(offer, { kind: Offer, yiaddr: ip, lease_seconds: Some(120U), })
    let before = server.snapshot().unwrap().revision
    // Without a matching SELECTING request, there is no extra second
    // to advertise and no lease to extend.
    let renewal = { ..next, kind: Request, ciaddr: ip, }
    assert_eq(server.receive(8UL, renewal), None)
    let ack = server.receive(8UL, selecting(next, ip)).unwrap()
    assert_eq(ack, { ..offer, kind: Ack, })
    let view = server.snapshot().unwrap()
    assert_eq(view.leases.length(), 1)
    assert_eq(view.leases[0].expires_at, 128UL)
    let edits = view.changes.filter(c => c.revision > before).map(c => c.event)
    if guard_second {
      assert_eq(edits, [Renewed(ip)])
    } else {
      assert_eq(edits, [Expired(ip), Bound(ip)])
    }
  }
}
