///|
test "pool validation excludes unusable subnets and conflicting infrastructure" {
  assert_true(@dhcp.Store::new(Lan, 4097) is None)
  let store = @dhcp.Store::new(Lan, 8).unwrap()
  let net = pool.network
  for
    invalid in [
      { ..pool, first: pool.last + 1U, },
      { ..pool, last: 0xc00002ffU, },
      { ..pool, last: 0xc0000301U, },
      { ..pool, first: net.server_id, },
      { ..pool, lease_seconds: 7U, },
      { ..pool, lease_seconds: 0xffffffffU, },
      { ..pool, network: { ..net, mask: 0xfffffe80U, }, },
      { ..pool, network: { ..net, mask: 0xfffffffeU, }, },
      { ..pool, network: { ..net, mask: 0xc0000000U, }, },
      { ..pool, network: { ..net, server_id: 0xc0000200U, }, },
      { ..pool, network: { ..net, router: 0xc0000301U, }, },
      { ..pool, network: { ..net, router: pool.last, }, },
      { ..pool, network: { ..net, dns: pool.first, }, },
      { ..pool, network: { ..net, dns: 0xc00002ffU, }, },
      { ..pool, network: { ..net, dns: 0x7f000001U, }, },
    ] {
    assert_true(@dhcp.Engine::start(store, invalid, 0UL) is None)
  }
  let wider = {
    ..pool,
    network: { ..net, mask: 0xfffffe00U, },
    first: 0xc00002ffU,
    last: 0xc0000300U,
  }
  let server = @dhcp.Engine::start(store, wider, 0UL).unwrap()
  assert_eq(
    bind(server, { ..discover(1), requested: Some(wider.last), }, 0UL),
    wider.last,
  )
  assert_eq(
    bind(server, { ..discover(2), requested: Some(wider.last), }, 0UL),
    wider.first,
  )
  assert_eq(server.receive(0UL, discover(3)), None)
}

///|
test "bounded stores and history do not grow with prefix size or traffic" {
  let network : @dhcp.Network = {
    mask: 0xff000000U,
    server_id: 0x0a000001U,
    router: 0x0a000001U,
    dns: 0x0a000001U,
  }
  let large = { ..pool, network, first: 0x0a000002U, last: 0x0afffffeU, }
  let store = @dhcp.Store::new(Radio, 64).unwrap()
  let server = @dhcp.Engine::start(store, large, 0UL).unwrap()
  // Interleave all DISCOVERs, retries, and competing REQUESTs.
  for i in 0..<64 {
    let req = { ..discover(i.to_byte()), requested: Some(large.first), }
    let address = large.first + i.reinterpret_as_uint()
    assert_eq(server.receive(1UL, req).unwrap().yiaddr, address)
    assert_eq(server.receive(1UL, req).unwrap().yiaddr, address)
  }
  assert_eq(server.snapshot().unwrap().counts.offered, 64)
  for i in 0..<64 {
    let address = large.first + i.reinterpret_as_uint()
    let req = {
      ..selecting(discover(i.to_byte()), address),
      server_id: Some(network.server_id),
    }
    let rival = { ..req, chaddr: discover(99).chaddr, }
    assert_eq(server.receive(2UL, rival).unwrap().kind, Nak)
    assert_eq(server.receive(2UL, req).unwrap().kind, Ack)
  }
  assert_eq(server.receive(2UL, discover(99)), None)
  let snapshot = server.snapshot().unwrap()
  assert_eq(snapshot.counts.available, 0)
  assert_eq(snapshot.counts.bound, 64)
  assert_eq(snapshot.leases.length(), 64)
  assert_eq(snapshot.changes.length(), 32)
  assert_eq(snapshot.changes[0].revision, snapshot.revision - 31UL)
  assert_eq(snapshot.changes[31].event, Exhausted)
  snapshot.leases.clear()
  snapshot.changes.clear()
  assert_eq(server.snapshot().unwrap().leases.length(), 64)
  assert_eq(server.snapshot().unwrap().changes.length(), 32)
  assert_true(server.tick(3602UL))
  assert_eq(server.snapshot().unwrap().counts.available, 64)
}

///|
test "replacement fences old owners and offers, rollback protects unexpired grants" {
  let store = @dhcp.Store::new(Lan, 8).unwrap()
  let initial = @dhcp.Engine::start(store, pool, 0UL).unwrap()
  assert_true(@dhcp.Engine::start(store, pool, 0UL) is None)
  let a = discover(1)
  let b = discover(2)
  let ip = bind(initial, a, 1UL)
  let pending = initial.receive(1UL, b).unwrap().yiaddr
  let before = initial.snapshot().unwrap()
  let next = { ..pool, first: pending, }
  let collision = { ..next, network: { ..pool.network, server_id: ip, }, }
  assert_true(initial.replace(collision, 2UL) is None)
  assert_true(initial.replace(next, 0UL) is None)
  assert_eq(initial.snapshot(), Some(before))
  let trial = initial.replace(next, 2UL).unwrap()
  assert_false(initial.current())
  assert_false(initial.tick(9999UL))
  assert_true(initial.snapshot() is None)
  assert_true(initial.replace(pool, 3UL) is None)
  assert_eq(initial.receive(3UL, a), None)
  initial.stop()
  assert_true(trial.current())
  assert_eq(trial.receive(3UL, selecting(b, pending)).unwrap().kind, Nak)
  assert_eq(trial.snapshot().unwrap().counts.bound, 0)
  assert_eq(trial.snapshot().unwrap().leases, before.leases)
  assert_eq(bind(trial, b, 3UL), pending)
  let renew = { ..a, kind: Request, ciaddr: ip, }
  assert_eq(trial.receive(4UL, renew).unwrap().kind, Nak)
  let rollback = trial.replace(pool, 5UL).unwrap()
  assert_eq(rollback.snapshot().unwrap().generation, 3UL)
  assert_eq(rollback.snapshot().unwrap().counts.bound, 2)
  assert_eq(rollback.receive(5UL, renew).unwrap().kind, Ack)
  assert_eq(
    bind(rollback, { ..discover(3), requested: Some(ip), }, 5UL),
    pending + 1U,
  )
  rollback.stop()
  assert_false(rollback.current())
  let restart = @dhcp.Engine::start(store, pool, 6UL).unwrap()
  assert_eq(restart.snapshot().unwrap().counts.bound, 3)
  assert_eq(rollback.receive(7UL, renew), None)
}

///|
test "a moved client keeps one confirmed binding and never two" {
  let server = engine()
  let a = discover(1)
  let ip = bind(server, a, 0UL)
  let next = server.replace({ ..pool, first: ip + 1U, }, 1UL).unwrap()
  let proposal = next.receive(1UL, a).unwrap()
  assert_eq(proposal.yiaddr, ip + 1U)
  assert_eq(next.snapshot().unwrap().leases[0].address, ip)
  assert_eq(bind(next, a, 1UL), ip + 1U)
  let moved = next.snapshot().unwrap()
  assert_eq(moved.leases.length(), 1)
  assert_eq(moved.leases[0].address, ip + 1U)
  assert_eq(moved.holds, [{ address: ip, expires_at: 3600UL, }])
  assert_eq(moved.counts.held, 0)
  let recovered = @dhcp.Store::new(Lan, 2).unwrap()
  assert_false(
    recovered.restore(moved.leases, 1UL, holds=[
      { address: ip + 1U, expires_at: 3600UL, },
    ]),
  )
  assert_true(recovered.restore(moved.leases, 1UL, holds=moved.holds))
  let restored = @dhcp.Engine::start(recovered, pool, 2UL).unwrap()
  assert_eq(restored.snapshot().unwrap().holds, moved.holds)
  assert_eq(restored.snapshot().unwrap().counts.available, 0)
  assert_eq(restored.receive(2UL, discover(2)), None)
}

///|
test "a lost ACK after an address change cannot expose the old lease on rollback" {
  let store = @dhcp.Store::new(Lan, 8, guard_second=true).unwrap()
  let initial = @dhcp.Engine::start(store, pool, 0UL).unwrap()
  let a = discover(1)
  let ip = bind(initial, a, 0UL)
  let trial = initial.replace({ ..pool, first: ip + 1U, }, 1UL).unwrap()
  let moved = trial.receive(1UL, a).unwrap()
  // The grant commits, but its ACK never reaches the client.
  assert_eq(trial.receive(1UL, selecting(a, moved.yiaddr)).unwrap().kind, Ack)
  let collision = {
    ..pool,
    first: ip + 1U,
    network: { ..pool.network, server_id: ip, },
  }
  assert_true(trial.replace(collision, 2UL) is None)
  let rollback = trial.replace({ ..pool, last: ip, }, 2UL).unwrap()
  let counts = rollback.snapshot().unwrap().counts
  assert_eq(counts.held, 1)
  assert_eq(counts.declined, 0)
  assert_eq(counts.available, 0)
  let rival = { ..discover(2), requested: Some(ip), }
  assert_eq(rollback.receive(2UL, rival), None)
  assert_eq(rollback.receive(3600UL, rival), None)
  assert_eq(rollback.receive(3601UL, rival).unwrap().yiaddr, ip)
  assert_eq(rollback.snapshot().unwrap().holds, [])
}

///|
test "subnet replacement rejects stale selections and protects both scopes on rollback" {
  let server = engine()
  let a = discover(1)
  let b = discover(2)
  let ip = bind(server, a, 0UL)
  let target : @dhcp.Pool = {
    network: {
      server_id: 0xc6336401U,
      mask: 0xffffff80U,
      router: 0xc6336401U,
      dns: 0xc6336401U,
    },
    first: 0xc6336402U,
    last: 0xc6336402U,
    lease_seconds: 8U,
  }
  let trial = server.replace(target, 1UL).unwrap()
  assert_eq(trial.receive(1UL, selecting(a, ip)), None)
  let reboot = { ..a, kind: Request, requested: Some(ip), }
  assert_eq(trial.receive(1UL, reboot).unwrap().kind, Nak)
  let offer = trial.receive(1UL, { ..b, requested: Some(ip), }).unwrap()
  assert_eq(offer.yiaddr, target.first)
  let select = {
    ..selecting(b, offer.yiaddr),
    server_id: Some(target.network.server_id),
  }
  assert_eq(trial.receive(1UL, select).unwrap().kind, Ack)
  let rollback = trial.replace(pool, 2UL).unwrap()
  assert_eq(rollback.receive(2UL, reboot).unwrap().kind, Ack)
  assert_eq(rollback.snapshot().unwrap().leases.length(), 2)
  let retry = rollback.replace(target, 3UL).unwrap()
  assert_eq(retry.receive(3UL, select).unwrap().kind, Nak)
  assert_eq(retry.receive(3UL, discover(3)), None)
  assert_eq(retry.receive(9UL, discover(3)).unwrap().yiaddr, target.first)
}

///|
test "same-boot restore is atomic, filters deadlines and rejects invalid identities and addresses" {
  let source = engine()
  let a = discover(1)
  let b = discover(2)
  let ip = bind(source, a, 0UL)
  let held = bind(source, b, 0UL)
  assert_eq(source.receive(1UL, { ..selecting(b, held), kind: Decline, }), None)
  let image = source.snapshot().unwrap()
  let lease = image.leases[0]
  let store = @dhcp.Store::new(Lan, 3).unwrap()
  for
    invalid in [
      { ..lease, address: pool.last, }, // duplicate client
      { ..lease, chaddr: b.chaddr, }, // duplicate address
      { ..lease, chaddr: b.chaddr, address: 0xffffffffU, },
      { ..lease, chaddr: b"", address: pool.last, },
      { ..lease, client_id: Some(b""), address: pool.last, },
      {
        ..lease,
        chaddr: b.chaddr,
        address: pool.last,
        expires_at: 0xffffffffffffffffUL,
      },
    ] {
    assert_false(store.restore([lease, invalid], 2UL))
  }
  assert_false(
    store.restore([lease], 2UL, conflicts=[{ address: ip, expires_at: 20UL, }]),
  )
  assert_false(
    store.restore([lease], 2UL, conflicts=[
      { address: held, expires_at: 603UL, },
    ]),
  )
  let expired = { ..lease, expires_at: 2UL, }
  assert_false(
    store.restore([lease, expired, expired], 2UL, conflicts=image.conflicts),
  )
  assert_true(store.restore([lease, expired], 2UL, conflicts=image.conflicts))
  assert_false(store.restore([], 2UL))
  assert_true(@dhcp.Engine::start(store, pool, 1UL) is None)
  let narrow = { ..pool, first: held + 1U, }
  let server = @dhcp.Engine::start(store, narrow, 2UL).unwrap()
  assert_eq(server.snapshot().unwrap().leases, image.leases)
  assert_eq(server.snapshot().unwrap().conflicts, image.conflicts)
  let previous = server.replace(pool, 3UL).unwrap()
  assert_eq(previous.snapshot().unwrap().counts.available, 1)
  assert_eq(previous.snapshot().unwrap().counts.declined, 1)
  assert_eq(
    previous.receive(4UL, { ..a, kind: Request, requested: Some(ip), }).unwrap().kind,
    Ack,
  )
  assert_eq(
    previous.receive(4UL, { ..b, requested: Some(held), }).unwrap().yiaddr,
    held + 1U,
  )
  assert_true(previous.tick(601UL))
  assert_eq(previous.snapshot().unwrap().conflicts, [])
  previous.stop()
  assert_false(store.restore([], 602UL))
}

///|
test "a clock truncated to seconds guards both deadlines across worker replacement" {
  let store = @dhcp.Store::new(Lan, 2, guard_second=true).unwrap()
  let server = @dhcp.Engine::start(store, pool, 10UL).unwrap()
  let a = { ..discover(1), lease_seconds: Some(600U), }
  let b = discover(2)
  let ip = bind(server, a, 10UL)
  let held = bind(server, b, 10UL)
  assert_eq(
    server.receive(10UL, { ..selecting(b, held), kind: Decline, }),
    None,
  )
  assert_eq(
    server.receive(609UL, selecting(a, ip)).unwrap().lease_seconds,
    Some(1U),
  )
  // A binding made at 10.9 s is still usable by this client at 610.1 s.
  assert_false(server.tick(610UL))
  let image = server.snapshot().unwrap()
  assert_eq(image.leases[0].expires_at, 610UL)
  assert_eq(image.conflicts[0].expires_at, 610UL)
  assert_eq(server.receive(610UL, a), None)
  assert_eq(server.receive(610UL, selecting(a, ip)), None)
  assert_eq(server.receive(610UL, { ..a, xid: 4U, }), None)
  assert_eq(server.receive(610UL, discover(3)), None)
  server.stop()
  let recovered = @dhcp.Store::new(Lan, 2, guard_second=true).unwrap()
  assert_true(recovered.restore(image.leases, 610UL, conflicts=image.conflicts))
  let next = @dhcp.Engine::start(recovered, pool, 610UL).unwrap()
  for address in [ip, held] {
    let collision = {
      ..pool,
      network: { ..pool.network, server_id: address, },
      first: pool.last,
    }
    assert_true(next.replace(collision, 610UL) is None)
  }
  assert_eq(next.receive(610UL, discover(3)), None)
  assert_true(next.tick(611UL))
  assert_eq(bind(next, discover(3), 611UL), ip)
  assert_eq(bind(next, discover(4), 611UL), held)
}

///|
test "Rescue has its own volatile scope and cannot import or advertise upstream services" {
  let store = @dhcp.Store::new(Rescue, 1).unwrap()
  assert_false(store.restore([], 0UL))
  assert_true(@dhcp.Engine::start(store, pool, 0UL) is None)
  let offline = { ..pool, network: { ..pool.network, router: 0U, }, }
  assert_true(@dhcp.Engine::start(store, offline, 0UL) is None)
  let standalone = { ..pool, network: { ..offline.network, dns: 0U, }, }
  let server = @dhcp.Engine::start(store, standalone, 0UL).unwrap()
  let lan = engine(capacity=1)
  assert_eq(bind(lan, discover(1), 0UL), pool.first)
  assert_eq(bind(server, discover(2), 0UL), pool.first)
  assert_eq(server.snapshot().unwrap().scope, Rescue)
  assert_eq(lan.snapshot().unwrap().scope, Lan)
}
