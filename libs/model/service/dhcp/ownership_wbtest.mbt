///|
/// Project real rows before each event. Intern Client keys across all
/// snapshots of a trace, including restore and generation replacement.
priv struct Trace {
  owners : Map[Client, Int32]
  mut engine : Engine
}

///|
fn Trace::id(self : Trace, key : Client) -> Int32 {
  if self.owners.get(key) is Some(id) {
    return id
  }
  let id = self.owners.length()
  self.owners[key] = id
  id
}

///|
let first_ip = 0xc0000264U

///|
fn Trace::view(self : Trace) -> Array[@audit.Cell] raise {
  let store = self.engine.store
  assert_true(store.size <= store.capacity)
  assert_true(store.changes.length() <= 32)
  let cells : Array[@audit.Cell] = Array::make(store.capacity.max(4), Free)
  let mut last = 0U
  let owners : Map[Client, Bool] = Map([])
  for row in store.slots() {
    assert_true(row.address > last)
    last = row.address
    cells[(row.address - first_ip).reinterpret_as_int()] = match row.state {
      Checking(p, token) => Checking(self.id(p.client), token, p.expires_at)
      Pending(p) => Pending(self.id(p.client), p.expires_at)
      Assigned(lease, _, offer) => {
        assert_eq(lease.address, row.address)
        let key = lease.client()
        assert_false(owners.contains(key))
        owners[key] = true
        if offer is Some(p) {
          assert_true(p.client == key)
        }
        Assigned(self.id(key), lease.expires_at, offer.map(p => p.expires_at))
      }
      Held(d) => Held(d)
      Quarantined(d) => Quarantined(d)
    }
  }
  cells
}

///|
fn Trace::verify(
  self : Trace,
  before : Array[@audit.Cell],
  edit : @audit.Edit,
  retry~ : Int32? = None,
) -> Unit raise {
  let store = self.engine.store
  let after = self.view()
  for i, prior in before {
    let next = after[i]
    if next == prior {
      continue
    }
    // A conflict may also start one more check in a different free slot.
    let action = if retry is Some(key) && prior is Free {
      @audit.Edit::Discover(key)
    } else {
      edit
    }
    if !@audit.allows(prior, next, action, store.now, store.guard_second) {
      fail(@debug.to_string((prior, next, action, store.now)))
    }
  }
}

///|
fn Trace::finish(
  self : Trace,
  check : AddressCheck,
  evidence : Evidence,
) -> Action raise {
  let before = self.view()
  let current = check.current()
  let action = check.finish(self.engine.store.now, evidence)
  if !current {
    assert_true(action is Done(None))
    assert_eq(self.view(), before)
  }
  let retry = if current && evidence is Occupied {
    Some(self.id(check.request.client()))
  } else {
    None
  }
  self.verify(before, Probe(check.token, current), retry~)
  action
}

///|
fn Trace::packet(
  self : Trace,
  req : Request,
  edit : @audit.Edit,
  direct~ : Bool = false,
) -> Action raise {
  let before = self.view()
  let now = self.engine.store.now
  let result = if direct {
    Action::Done(self.engine.prepare(now, req))
  } else {
    self.engine.begin(now, req)
  }
  self.verify(before, edit)
  if edit is Grant(owner) {
    let after = self.view()
    // A replay may leave a binding unchanged. An ACK for an offer
    // must install it, and each installation must carry its own ACK.
    if result is Done(Some(ticket)) &&
      ticket.reply.kind == Ack &&
      req.requested is Some(address) {
      assert_eq(ticket.reply.yiaddr, address)
      let index = (address - first_ip).reinterpret_as_int()
      if before[index] is Pending(_, _) {
        assert_true(after[index] is Assigned(_, _, _))
      }
    }
    for index, prior in before {
      if prior is Pending(_, _) && after[index] is Assigned(_, _, _) {
        let address = first_ip + index.reinterpret_as_uint()
        assert_eq(req.requested, Some(address))
        guard result is Done(Some(ticket)) && ticket.at(now) is Some(ack) else {
          fail("new assignment without a current ACK")
        }
        assert_eq(ack.kind, Ack)
        assert_eq(ack.yiaddr, address)
        let ttl = ack.lease_seconds.unwrap().to_uint64()
        assert_true(
          @audit.transfer(
            FixedArray::from_array(before),
            FixedArray::from_array(after),
            index,
            owner,
            now,
            now + ttl,
          ),
        )
      }
    }
  }
  result
}

///|
fn Trace::tick(self : Trace, now : UInt64) -> Unit raise {
  let before = self.view()
  ignore(self.engine.tick(now))
  self.verify(before, Tick)
}

///|
fn Trace::restart(self : Trace) -> Unit raise {
  let engine = self.engine
  let before = self.view()
  let snapshot = engine.snapshot().unwrap()
  let old = engine.store
  engine.stop()
  self.verify(before, Retire)
  let durable = self.view()
  let fresh = Store::new(Lan, old.capacity, guard_second=old.guard_second).unwrap()
  assert_true(
    fresh.restore(
      snapshot.leases,
      old.now,
      conflicts=snapshot.conflicts,
      holds=snapshot.holds,
    ),
  )
  self.engine = Engine::start(fresh, engine.pool, old.now).unwrap()
  assert_eq(self.view(), durable)
}

///|
test "lease edits preserve ownership across contention, movement and recovery" {
  let pool : Pool = {
    network: {
      server_id: 0xc0000201U,
      mask: 0xffffff00U,
      router: 0xc0000201U,
      dns: 0xc0000235U,
    },
    first: first_ip,
    last: first_ip + 1U,
    lease_seconds: 120U,
  }
  let request : Request = {
    kind: Discover,
    chaddr: b"\x02\x00\x00\x00\x00\x01",
    client_id: None,
    xid: 7U,
    ciaddr: 0U,
    broadcast: false,
    server_id: None,
    requested: None,
    hostname: None,
    lease_seconds: Some(8U),
    parameters: None,
  }
  let other = {
    ..request,
    client_id: Some(b"\x00second"),
    chaddr: b"\x02\x00\x00\x00\x00\x02",
  }
  let server = Some(pool.network.server_id)
  try_completions(pool, request, other)
  for guard_second in [true, false] {
    let trace : Trace = {
      owners: Map([]),
      engine: Engine::start(
        Store::new(Lan, 4, guard_second~).unwrap(),
        pool,
        0UL,
      ).unwrap(),
    }
    let a = trace.id(request.client())
    let b = trace.id(other.client())
    guard trace.packet(request, Discover(a)) is Check(first) else {
      fail("first")
    }
    guard trace.packet(other, Discover(b)) is Check(second) else {
      fail("second")
    }
    assert_true(trace.packet(request, Discover(a)) is Done(None))
    ignore(trace.finish(second, Inconclusive))
    guard trace.packet(other, Discover(b)) is Check(reused) else {
      fail("reuse")
    }
    ignore(trace.finish(second, Silent))
    ignore(trace.finish(reused, Silent))
    ignore(trace.finish(first, Silent))
    let grant = {
      ..request,
      kind: Request,
      requested: Some(first.address),
      server_id: server,
    }
    guard trace.packet(grant, Grant(a)) is Done(Some(ack)) else {
      fail("grant")
    }
    let committed = trace.view()
    ignore(trace.packet(grant, Grant(a)))
    assert_eq(trace.view(), committed)
    let decline = {
      ..other,
      kind: Decline,
      lease_seconds: None,
      requested: Some(reused.address),
      server_id: server,
    }
    ignore(trace.packet(decline, Decline(b)))
    assert_true(ack.at(0UL) is None)
    trace.tick(1UL)
    let renew = { ..request, kind: Request, ciaddr: first.address, xid: 8U, }
    ignore(trace.packet(renew, Grant(a)))
    let longer = { ..request, xid: 9U, lease_seconds: Some(120U), }
    ignore(trace.packet(longer, Discover(a)))
    trace.tick(9UL)
    trace.tick(10UL)
    assert_true(trace.view()[0] is Pending(_, _))
    ignore(trace.packet({ ..grant, xid: 9U, }, Grant(a)))
    let old = trace.engine
    let before = trace.view()
    trace.engine = old
      .replace({ ..pool, first: first_ip + 2U, last: first_ip + 3U, }, 10UL)
      .unwrap()
    trace.verify(before, Retire)
    assert_false(old.current())
    guard trace.packet(request, Discover(a)) is Check(probe) else {
      fail("move")
    }
    guard trace.finish(probe, Occupied) is Check(next) else { fail("retry") }
    ignore(trace.finish(next, Silent))
    ignore(trace.packet({ ..grant, requested: Some(next.address), }, Grant(a)))
    assert_true(trace.view()[0] is Held(_))
    trace.restart()
    ignore(trace.finish(next, Occupied))
    let release = {
      ..request,
      kind: Release,
      lease_seconds: None,
      ciaddr: next.address,
      server_id: server,
    }
    ignore(trace.packet(release, Release(a)))
    guard trace.packet(request, Discover(a)) is Check(cancel) else {
      fail("release")
    }
    ignore(
      trace.packet(
        {
          ..grant,
          server_id: Some(0xc0000202U),
          requested: Some(cancel.address),
        },
        Withdraw(a),
      ),
    )
    ignore(trace.finish(cancel, Silent))
    trace.tick(610UL)
    trace.tick(611UL)
    assert_eq(trace.view(), [Free, Free, Free, Free])
  }
}

///|
/// Both clients may finish first. Deliver each result twice, including
/// the instant the two-second checks expire. No sleeps or simulated engine.
fn try_completions(pool : Pool, a : Request, b : Request) -> Unit raise {
  let evidence : Array[Evidence] = [Silent, Occupied, Inconclusive]
  for first in [0, 1] {
    for now in [0UL, 1UL, 2UL] {
      for left in evidence {
        for right in evidence {
          let trace : Trace = {
            owners: Map([]),
            engine: Engine::start(Store::new(Lan, 2).unwrap(), pool, 0UL).unwrap(),
          }
          guard trace.packet(a, Discover(trace.id(a.client()))) is Check(x) &&
            trace.packet(b, Discover(trace.id(b.client()))) is Check(y) else {
            fail("two checks expected")
          }
          let both = [x, y]
          trace.tick(now)
          for (i, result) in [(first, left), (1 - first, right)] {
            let check = both[i]
            assert_eq(check.current(), now < 2UL)
            ignore(trace.finish(check, result))
            assert_false(check.current())
            ignore(trace.finish(check, result))
          }
        }
      }
    }
  }
}
