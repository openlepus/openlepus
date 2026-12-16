///|
fn reserve(index : Byte, address : UInt32) -> @dhcp.Reservation {
  { chaddr: discover(index).chaddr, address, }
}

///|
test "reservations validate before claiming a store or retiring live offers" {
  let store = @dhcp.Store::new(Lan, 4).unwrap()
  let first = reserve(1, pool.first)
  let last = reserve(2, pool.last)
  for
    invalid in [
      [first, reserve(3, pool.first)],
      [first, reserve(1, pool.last)],
      [reserve(2, pool.first - 1U)],
      [reserve(2, pool.last + 1U)],
      [{ ..first, chaddr: b"", }],
      [{ ..first, chaddr: Bytes::make(6, 0), }],
      [{ ..first, chaddr: b"\x01\x00\x00\x00\x00\x01", }],
    ] {
    assert_true(
      @dhcp.Engine::start(store, pool, 0UL, reservations=invalid) is None,
    )
  }
  let server = @dhcp.Engine::start(store, pool, 0UL, reservations=[last]).unwrap()
  let client = discover(2)
  assert_eq(server.receive(0UL, client).unwrap().yiaddr, pool.last)
  let before = server.snapshot()
  assert_true(server.replace(pool, 1UL, reservations=[last, last]) is None)
  assert_eq(server.snapshot(), before)
  assert_eq(
    server.receive(1UL, selecting(client, pool.last)).unwrap().kind,
    Ack,
  )
  let large = { ..pool, last: pool.first + 32U, }
  let rows = Array::makei(33, i => {
    reserve(i.to_byte(), pool.first + i.reinterpret_as_uint())
  })
  assert_true(server.replace(large, 2UL, reservations=rows) is None)
  ignore(rows.pop())
  assert_true(server.replace(large, 2UL, reservations=rows) is Some(_))
}

///|
test "radio and transient Rescue reject reservations even for valid pools" {
  for scope in [@dhcp.Radio, Rescue] {
    let store = @dhcp.Store::new(scope, 4).unwrap()
    let isolated = {
      ..pool,
      network: { ..pool.network, router: 0U, dns: 0U, },
    }
    let rows = [reserve(1, pool.first)]
    assert_true(
      @dhcp.Engine::start(store, isolated, 0UL, reservations=rows) is None,
    )
    let active = @dhcp.Engine::start(store, isolated, 0UL).unwrap()
    assert_true(active.replace(isolated, 1UL, reservations=rows) is None)
    assert_true(active.current())
  }
}

///|
test "unclaimed reservations are unavailable to dynamic clients in a four-address pool" {
  let rows = [
    reserve(1, pool.last),
    reserve(2, pool.first),
    reserve(3, pool.first + 1U),
  ]
  let store = @dhcp.Store::new(Lan, 4).unwrap()
  let server = @dhcp.Engine::start(store, pool, 0UL, reservations=rows).unwrap()
  rows.clear()
  let counts = server.snapshot().unwrap().counts
  assert_eq(counts.total, 4)
  assert_eq(counts.available, 1)
  assert_eq(counts.bound, 0)
  let dynamic = { ..discover(4), requested: Some(pool.first), }
  assert_eq(bind(server, dynamic, 0UL), pool.first + 2U)
  assert_eq(server.snapshot().unwrap().counts.available, 0)
  assert_eq(server.receive(1UL, discover(5)), None)
  assert_eq(server.snapshot().unwrap().changes.last().unwrap().event, Exhausted)
  let pinned = { ..discover(1), requested: Some(pool.first), }
  assert_eq(server.receive(2UL, pinned).unwrap().yiaddr, pool.last)
  assert_eq(server.snapshot().unwrap().counts.available, 0)
  assert_eq(bind(server, pinned, 2UL), pool.last)
  assert_eq(bind(server, discover(2), 2UL), pool.first)
  assert_eq(bind(server, discover(3), 2UL), pool.first + 1U)
  let full = server.snapshot().unwrap().counts
  assert_eq(full.bound, 4)
  assert_eq(full.available, 0)
  assert_eq(server.receive(3UL, discover(6)), None)
  let ordinary = server.replace(pool, 4UL).unwrap()
  let release = {
    ..pinned,
    kind: Release,
    requested: None,
    server_id: Some(pool.network.server_id),
    ciaddr: pool.last,
  }
  assert_eq(ordinary.receive(5UL, release), None)
  assert_eq(ordinary.snapshot().unwrap().counts.available, 1)
  assert_eq(bind(ordinary, discover(6), 5UL), pool.last)
}

///|
test "a reservation selects an address without merging option 61 identities" {
  let owner = { ..discover(1), client_id: Some(b"\x00first"), }
  let changed = { ..owner, client_id: Some(b"\x00second"), }
  let moved = { ..owner, chaddr: discover(2).chaddr, }
  let server = engine()
    .replace(pool, 0UL, reservations=[reserve(1, pool.last)])
    .unwrap()
  let ip = pool.last
  assert_eq(server.receive(0UL, owner).unwrap().yiaddr, ip)
  assert_eq(server.receive(0UL, moved), None)
  assert_false(
    server.receive(0UL, selecting(moved, ip)) is Some({ kind: Ack, .. }),
  )
  assert_eq(bind(server, owner, 1UL), ip)
  let release = {
    ..owner,
    kind: Release,
    ciaddr: ip,
    server_id: Some(pool.network.server_id),
  }
  for other in [changed, discover(1), moved] {
    assert_eq(server.receive(2UL, other), None)
    assert_false(
      server.receive(2UL, { ..other, kind: Request, ciaddr: ip, })
      is Some({ kind: Ack, .. }),
    )
    assert_eq(
      server.receive(2UL, {
        ..release,
        chaddr: other.chaddr,
        client_id: other.client_id,
      }),
      None,
    )
    assert_eq(server.snapshot().unwrap().leases[0].client_id, owner.client_id)
  }
  assert_eq(server.receive(3UL, release), None)
  assert_eq(server.snapshot().unwrap().counts.available, 3)
  assert_eq(bind(server, changed, 3UL), ip)
}

///|
test "option 61 can move between dynamic clients but cannot bypass a reservation" {
  let rows = [reserve(1, pool.last)]
  let server = engine().replace(pool, 0UL, reservations=rows).unwrap()
  let req = { ..discover(2), client_id: Some(b"\x00opaque"), }
  let ip = bind(server, req, 0UL)
  let renew = { ..req, kind: Request, ciaddr: ip, }
  let fixed = { ..renew, chaddr: discover(1).chaddr, }
  assert_eq(server.receive(1UL, fixed), None)
  let moved = { ..renew, chaddr: discover(3).chaddr, }
  assert_eq(server.receive(2UL, moved).unwrap().kind, Ack)
  let selected = server
    .replace(pool, 3UL, reservations=[reserve(3, pool.last)])
    .unwrap()
  assert_eq(selected.receive(4UL, renew), None)
  let current = selected.snapshot().unwrap()
  assert_eq(current.leases[0].chaddr, moved.chaddr)
  assert_eq(current.counts.available, 2)
}

///|
test "rollback and restart protect a different holder without extending its promise" {
  let store = @dhcp.Store::new(Lan, 8, guard_second=true).unwrap()
  let rows = [reserve(1, pool.first)]
  let confirmed = @dhcp.Engine::start(store, pool, 0UL, reservations=rows).unwrap()
  let trial = confirmed.replace(pool, 1UL).unwrap()
  let client = {
    ..discover(2),
    lease_seconds: Some(8U),
    client_id: Some(b"\x00A"),
  }
  let ip = bind(trial, client, 1UL)
  assert_eq(ip, pool.first)
  let rollback = trial.replace(pool, 2UL, reservations=rows).unwrap()
  let reboot = { ..client, kind: Request, requested: Some(ip), }
  assert_eq(rollback.receive(2UL, reboot).unwrap().lease_seconds, Some(7U))
  assert_eq(rollback.receive(2UL, discover(1)), None)
  assert_eq(
    rollback.receive(2UL, { ..discover(1), client_id: client.client_id, }),
    None,
  )
  assert_eq(bind(rollback, discover(3), 2UL), ip + 1U)
  let snapshot = rollback.snapshot().unwrap()
  assert_eq(snapshot.counts.available, 2)
  assert_eq(snapshot.leases[0].expires_at, 9UL)
  let fresh = @dhcp.Store::new(Lan, 8, guard_second=true).unwrap()
  assert_true(fresh.restore(snapshot.leases, 3UL))
  let restart = @dhcp.Engine::start(fresh, pool, 3UL, reservations=rows).unwrap()
  let renew = { ..client, kind: Request, ciaddr: ip, }
  assert_eq(restart.receive(4UL, renew).unwrap().lease_seconds, Some(5U))
  assert_eq(restart.receive(9UL, renew), None)
  assert_eq(restart.receive(9UL, discover(1)), None)
  assert_eq(bind(restart, discover(1), 10UL), ip)
  assert_eq(restart.snapshot().unwrap().counts.available, 2)
}

///|
test "a changed reservation cannot free an old address on a lost ACK" {
  let req = { ..discover(1), lease_seconds: Some(8U), }
  let fixed = [reserve(1, pool.last)]
  let initial = engine().replace(pool, 0UL, reservations=fixed).unwrap()
  assert_eq(bind(initial, req, 0UL), pool.last)
  let shifted = { ..pool, last: pool.last - 1U, }
  let trial = initial
    .replace(shifted, 1UL, reservations=[reserve(1, pool.first)])
    .unwrap()
  assert_eq(bind(trial, req, 1UL), pool.first)
  let rollback = trial.replace(pool, 2UL, reservations=fixed).unwrap()
  assert_eq(rollback.snapshot().unwrap().counts.available, 2)
  assert_eq(rollback.snapshot().unwrap().counts.held, 1)
  assert_eq(rollback.receive(2UL, req), None)
  let renewal = { ..req, kind: Request, ciaddr: pool.first, }
  assert_eq(rollback.receive(3UL, renewal).unwrap().lease_seconds, Some(6U))
  assert_eq(bind(rollback, req, 8UL), pool.last)
  assert_eq(rollback.snapshot().unwrap().holds, [
    { address: pool.first, expires_at: 9UL, },
  ])
}

///|
test "a restored quarantine or previous address hold blocks only its reservation" {
  let store = @dhcp.Store::new(Lan, 4).unwrap()
  let rows = [reserve(1, pool.first), reserve(2, pool.last)]
  assert_true(
    store.restore([], 0UL, holds=[{ address: pool.first, expires_at: 5UL, }], conflicts=[
      { address: pool.last, expires_at: 10UL, },
    ]),
  )
  let server = @dhcp.Engine::start(store, pool, 0UL, reservations=rows).unwrap()
  assert_eq(server.snapshot().unwrap().counts.available, 2)
  assert_eq(server.receive(1UL, discover(1)), None)
  assert_eq(server.receive(1UL, discover(2)), None)
  assert_eq(bind(server, discover(3), 1UL), pool.first + 1U)
  assert_eq(bind(server, discover(1), 5UL), pool.first)
  assert_eq(bind(server, discover(2), 10UL), pool.last)
  assert_eq(server.snapshot().unwrap().counts.available, 1)
}
