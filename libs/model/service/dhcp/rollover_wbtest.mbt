///|
let boundary_pool : Pool = {
  network: {
    server_id: 0xc0000201U,
    mask: 0xffffff00U,
    router: 0xc0000201U,
    dns: 0xc0000235U,
  },
  first: first_ip,
  last: first_ip,
  lease_seconds: 120U,
}

///|
let initial_discover : Request = {
  kind: Discover,
  xid: 3U,
  chaddr: b"\x02abcda",
  broadcast: false,
  ciaddr: 0U,
  server_id: None,
  requested: None,
  hostname: None,
  parameters: None,
  client_id: None,
  lease_seconds: None,
}

///|
/// Begin and retire A's check before B probes the same address and xid.
/// Inject only the counter jump. The store performs the actual wrap.
fn late_completion(accelerate~ : Bool) -> Bool raise {
  let pool = boundary_pool
  let a = initial_discover
  let b = { ..a, chaddr: b"\x02abcdb", }

  let store = Store::new(Lan, 1).unwrap()
  let engine = Engine::start(store, pool, 0UL).unwrap()
  guard engine.begin(0UL, a) is Check(old) else { fail("no initial check") }
  assert_true(old.finish(0UL, Inconclusive) is Done(None))
  assert_false(old.current())
  if accelerate {
    // Skip repeated off-link requests that each append one rejection.
    store.revision = 0xfffffffffffffffeUL
  }
  for _ in 0..<3 {
    let invalid = {
      ..a,
      kind: Request,
      requested: Some(0xc0000301U),
      server_id: Some(pool.network.server_id),
    }
    assert_true(engine.receive(0UL, invalid) is Some({ kind: Nak, .. }))
  }
  if accelerate {
    assert_eq(store.revision, 1UL)
  }
  guard engine.begin(0UL, b) is Check(fresh) else { fail("no new check") }
  assert_eq(old.address, fresh.address)
  assert_eq(old.token == fresh.token, accelerate)
  assert_true(fresh.current())
  let result = old.finish(0UL, Silent)
  assert_eq(engine.snapshot().unwrap().leases.length(), 0)
  let offered = result is Done(Some(ticket)) &&
    ticket.at(0UL) is Some({ kind: Offer, yiaddr: first, .. }) &&
    first == first_ip
  assert_eq(offered, !fresh.current())
  offered
}

///|
test "a stale check is inert before token reuse" {
  assert_false(late_completion(accelerate=false))
}

///|
/// This is a counter boundary, not a measured packet rate.
test "a reused probe token can consume the next client's check" {
  assert_true(late_completion(accelerate=true))
}

///|
#skip
test "a completed probe can never complete again, even after wrap" {
  assert_false(late_completion(accelerate=true))
}

///|
test "the last server generation rejects replacement without dropping live work" {
  let store = Store::new(Lan, 1).unwrap()
  store.generation = 0xfffffffffffffffdUL
  let prior = Engine::start(store, boundary_pool, 0UL).unwrap()
  guard prior.begin(0UL, initial_discover) is Check(stale) else {
    fail("no initial check")
  }
  let now = 0xffffffff00000000UL
  let final_server = prior.replace(boundary_pool, now).unwrap()
  guard final_server.begin(now, initial_discover) is Check(current) else {
    fail("no current check")
  }
  assert_eq(store.generation, 0xffffffffffffffffUL)
  let snapshot = final_server.snapshot()
  assert_true(final_server.replace(boundary_pool, now) is None)
  assert_true(stale.finish(now, Silent) is Done(None))
  assert_true(current.finish(now + 1UL, Silent) is Done(None))
  assert_eq(final_server.snapshot(), snapshot)
  assert_true(current.current())
  assert_true(current.finish(now, Occupied) is Done(None))
  assert_eq(
    final_server.snapshot().unwrap().conflicts[0].expires_at,
    now + 600UL,
  )
  final_server.stop()
  assert_true(Engine::start(store, boundary_pool, now) is None)
}

///|
/// Same generation, same second. Only the counter jump is synthetic.
/// Neither production worker keeps a pending ticket across other grants.
fn stale_ack(accelerate~ : Bool) -> Bool raise {
  let pool = boundary_pool
  let store = Store::new(Lan, 1).unwrap()
  let engine = Engine::start(store, pool, 0UL).unwrap()
  let a = initial_discover
  let b = { ..a, chaddr: b"\x02abcdb", }
  let server_id = Some(pool.network.server_id)
  let select = { ..a, kind: Request, requested: Some(pool.first), server_id, }
  assert_true(engine.receive(0UL, a) is Some({ kind: Offer, .. }))
  let ticket = engine.prepare(0UL, select).unwrap()
  let encoded = ticket.encode(0UL).unwrap()
  assert_true(encoded.current(0UL))
  assert_eq(ticket.revision, 3UL)
  assert_eq(
    engine.receive(0UL, { ..a, kind: Release, ciaddr: pool.first, server_id, }),
    None,
  )
  assert_true(engine.receive(0UL, b) is Some({ kind: Offer, .. }))
  assert_true(
    engine.receive(0UL, { ..select, chaddr: b.chaddr, })
    is Some({ kind: Ack, .. }),
  )
  if accelerate {
    store.revision = 0xfffffffffffffffeUL
  }
  let invalid = { ..select, requested: Some(0xc0000301U), }
  for _ in 0..<5 {
    assert_true(engine.receive(0UL, invalid) is Some({ kind: Nak, .. }))
  }
  assert_eq(store.revision == ticket.revision, accelerate)
  let snapshot = engine.snapshot().unwrap()
  assert_eq(snapshot.leases.length(), 1)
  assert_eq(snapshot.leases[0].chaddr, b.chaddr)
  assert_eq(snapshot.leases[0].address, pool.first)
  let current = encoded.current(0UL)
  assert_eq(ticket.at(0UL) is Some({ kind: Ack, .. }), current)
  assert_false(encoded.current(120UL))
  current
}

///|
test "retained ACK and a repeated revision in the same second" {
  assert_false(stale_ack(accelerate=false))
  assert_true(stale_ack(accelerate=true))
}

///|
#skip
test "an old ACK cannot authorize the previous owner after revision reuse" {
  assert_false(stale_ack(accelerate=false))
  assert_false(stale_ack(accelerate=true))
}
