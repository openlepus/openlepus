///|
let device = b"\x52\x54\x00\x00\x03\x01"

///|
fn checking(action : @dhcp.Action) -> @dhcp.AddressCheck raise {
  guard action is Check(check) else { fail("expected an address check") }
  check
}

///|
fn answer(action : @dhcp.Action, now~ : UInt64 = 10UL) -> @dhcp.Reply raise {
  guard action is Done(Some(pending)) && pending.at(now) is Some(reply) else {
    fail("expected a current reply")
  }
  reply
}

///|
test "both observers require a fully drained queue after the send window" {
  let server = engine(capacity=1)
  let check = checking(server.begin(10UL, discover(1)))
  let probe = check.sent(device, 10995UL)
  assert_true(probe.observe(Drained(11000UL)) is None)
  assert_true(probe.observe(Busy(11093UL)) is None)
  assert_true(probe.observe(Drained(11094UL)) is None)
  assert_eq(server.snapshot().unwrap().counts.offered, 0)
  let evidence = probe.observe(Drained(11095UL)).unwrap()
  assert_true(evidence is Silent)
  let reply = answer(probe.check.finish(11UL, evidence), now=11UL)
  assert_eq(reply.yiaddr, pool.first)
  assert_true(probe.observe(Drained(11096UL)) is Some(Inconclusive))
  assert_true(probe.check.finish(11UL, evidence) is Done(None))
}

///|
test "clock reversal, link failure and a busy queue withdraw unchecked addresses" {
  let server = engine(capacity=1)
  for event in [@dhcp.Drained(9999UL), Failed, Busy(10100UL)] {
    let check = checking(server.begin(10UL, discover(1)))
    let probe = check.sent(device, 10000UL)
    let evidence = probe.observe(event).unwrap()
    assert_true(evidence is Inconclusive)
    assert_true(check.finish(10UL, evidence) is Done(None))
    assert_eq(server.snapshot().unwrap().counts.available, 1)
  }
  let check = checking(server.begin(10UL, discover(1)))
  let probe = check.sent(device, 0xfffffffffffffff0UL)
  assert_true(probe.observe(Drained(0xffffffffffffffffUL)) is None)
  server.stop()
}

///|
test "only the checked candidate and a consistent peer reply establish occupancy" {
  let server = engine()
  let outside = { ..discover(1), requested: Some(0xc0000201U), }
  let check = checking(server.begin(10UL, outside))
  let query = @hex.decode(
    "ffffffffffff52540000030108060001080006040001525400000301c0000201000000000000c0000264",
  )
  assert_eq(check.arp_request(device), Some(query))
  assert_eq(check.arp_request(b""), None)
  let reply = @hex.decode(
    "52540000030102112233445508060001080006040002021122334455c0000264525400000301c0000201",
  )
  let probe = check.sent(device, 10000UL)
  assert_true(probe.observe(Arp(query[:])) is None)
  assert_true(probe.observe(Arp(reply[:])) is Some(Occupied))
  assert_true(check.matches(device, reply[:]))
  assert_true(check.matches(device, (reply + Bytes::make(18, 0))[:]))
  assert_false(check.matches(device, query[:]))
  for i in 0..<42 {
    assert_false(check.matches(device, reply[:i]))
    let other = reply.to_fixedarray()
    other[i] = other[i] ^ 1
    assert_false(check.matches(device, Bytes::from_array(other[:])[:]))
  }
  for mac in [device, Bytes::make(6, 0), Bytes::make(6, 1)] {
    let invalid = device +
      mac +
      reply[12:22].to_owned() +
      mac +
      reply[28:].to_owned()
    assert_false(check.matches(device, invalid[:]))
  }
  let next = checking(check.finish(10UL, Occupied))
  assert_false(check.current())
  assert_false(check.matches(device, reply[:]))
  assert_true(next.current())
  assert_false(next.matches(device, reply[:]))
  assert_eq(check.arp_request(device), None)
  assert_eq(answer(next.finish(10UL, Silent)).yiaddr, pool.first + 1U)
}

///|
test "concurrent checks cannot be selected, rebooted or collected twice" {
  let server = engine()
  let a = discover(1)
  let b = discover(2)
  let first = checking(server.begin(10UL, a))
  assert_true(server.begin(10UL, a) is Done(None))
  assert_true(server.begin(10UL, { ..a, xid: 2U, }) is Done(None))
  let second = checking(
    server.begin(10UL, { ..b, requested: Some(pool.first), }),
  )
  let counts = server.snapshot().unwrap().counts
  assert_eq(counts.available, 2)
  assert_eq(counts.offered, 0)
  let claim = selecting(a, pool.first)
  assert_eq(answer(server.begin(10UL, claim)).kind, Nak)
  assert_true(server.begin(10UL, { ..claim, server_id: None, }) is Done(None))
  assert_true(server.begin(10UL, { ..claim, kind: Decline, }) is Done(None))
  let other = answer(second.finish(10UL, Silent))
  assert_eq(other.yiaddr, pool.first + 1U)
  let alt = checking(first.finish(10UL, Occupied))
  assert_true(first.finish(10UL, Silent) is Done(None))
  assert_eq(answer(server.begin(10UL, claim)).kind, Nak)
  let address = answer(alt.finish(10UL, Silent)).yiaddr
  assert_eq(address, pool.first + 2U)
  assert_eq(answer(server.begin(10UL, a)).yiaddr, address)
  assert_eq(answer(server.begin(10UL, selecting(a, address))).kind, Ack)
  assert_eq(answer(server.begin(10UL, selecting(b, other.yiaddr))).kind, Ack)
  let state = server.snapshot().unwrap()
  assert_eq(state.conflicts, [{ address: pool.first, expires_at: 610UL, }])
  assert_eq(state.counts.bound, 2)
  assert_eq(state.counts.offered, 0)
}

///|
test "reservation conflicts do not spill into dynamic assignments" {
  let policy = [reserve(1, pool.last)]
  let server = engine().replace(pool, 1UL, reservations=policy).unwrap()
  let owner = discover(1)
  let check = checking(server.begin(10UL, owner))
  assert_true(check.finish(10UL, Occupied) is Done(None))
  assert_true(server.begin(10UL, owner) is Done(None))
  assert_eq(server.snapshot().unwrap().conflicts, [
    { address: pool.last, expires_at: 610UL, },
  ])
  let other = checking(
    server.begin(10UL, { ..discover(2), requested: Some(pool.last), }),
  )
  assert_eq(answer(other.finish(10UL, Silent)).yiaddr, pool.first)
  assert_true(server.begin(609UL, owner) is Done(None))
  let fresh = checking(server.begin(610UL, owner))
  assert_eq(answer(fresh.finish(610UL, Silent), now=610UL).yiaddr, pool.last)
}

///|
test "a single discovery has a four-address budget even on a larger LAN" {
  for last in [pool.last, pool.last + 1U] {
    let server = engine().replace({ ..pool, last, }, 1UL).unwrap()
    let mut action = server.begin(10UL, discover(1))
    for _ in 0..<4 {
      action = checking(action).finish(10UL, Occupied)
    }
    assert_true(action is Done(None))
    let state = server.snapshot().unwrap()
    assert_eq(state.counts.declined, 4)
    assert_eq(state.counts.offered, 0)
    let retry = server.begin(10UL, discover(1))
    if last == pool.last {
      assert_true(retry is Done(None))
    } else {
      assert_eq(answer(checking(retry).finish(10UL, Silent)).yiaddr, last)
    }
  }
}

///|
test "failure, expiry, withdrawal, replacement and stop fence late results" {
  let server = engine(capacity=1)
  let a = discover(1)
  let failed = checking(server.begin(10UL, a))
  assert_true(failed.finish(10UL, Inconclusive) is Done(None))
  let expired = checking(server.begin(10UL, a))
  assert_true(failed.finish(10UL, Occupied) is Done(None))
  assert_true(expired.finish(9UL, Silent) is Done(None))
  assert_true(expired.finish(12UL, Silent) is Done(None))
  let withdrawn = checking(server.begin(12UL, a))
  let foreign = {
    ..selecting(a, pool.first),
    server_id: Some(pool.network.dns),
  }
  assert_true(server.begin(12UL, foreign) is Done(None))
  let replaced = checking(server.begin(12UL, a))
  assert_true(withdrawn.finish(12UL, Occupied) is Done(None))
  let smaller = { ..pool, last: pool.first, }
  let current = server.replace(smaller, 12UL).unwrap()
  let stopped = checking(current.begin(12UL, a))
  assert_true(replaced.finish(12UL, Occupied) is Done(None))
  assert_true(replaced.finish(12UL, Silent) is Done(None))
  assert_eq(current.snapshot().unwrap().conflicts, [])
  current.stop()
  assert_true(stopped.finish(12UL, Silent) is Done(None))
}

///|
test "a valid binding bypasses checks while release and expiry require fresh evidence" {
  let server = engine(capacity=1)
  let a = { ..discover(1), lease_seconds: Some(8U), }
  let open = checking(server.begin(10UL, a))
  let initial = answer(open.finish(10UL, Silent))
  let select = selecting(a, initial.yiaddr)
  assert_eq(answer(server.begin(10UL, select)).kind, Ack)
  let renew = { ..a, kind: Request, ciaddr: pool.first, }
  assert_eq(answer(server.begin(10UL, renew)).kind, Ack)
  assert_eq(
    answer(server.begin(10UL, { ..select, server_id: None, })).kind,
    Ack,
  )
  assert_eq(answer(server.begin(10UL, a)), initial)
  let release = {
    ..renew,
    kind: Release,
    server_id: select.server_id,
    lease_seconds: None,
  }
  assert_true(server.begin(10UL, release) is Done(None))
  let reused = checking(server.begin(10UL, a))
  assert_eq(answer(reused.finish(10UL, Silent)), initial)
  assert_eq(answer(server.begin(10UL, select)).kind, Ack)
  let after_expiry = checking(server.begin(18UL, a))
  assert_eq(answer(after_expiry.finish(18UL, Silent), now=18UL), initial)
  let decline = { ..select, kind: Decline, lease_seconds: None, }
  assert_true(server.begin(18UL, decline) is Done(None))
  assert_true(server.begin(18UL, release) is Done(None))
  assert_true(server.begin(18UL, discover(2)) is Done(None))
  assert_eq(server.snapshot().unwrap().conflicts, [
    { address: pool.first, expires_at: 618UL, },
  ])
}

///|
test "an earlier check expires while a later reply is being processed" {
  for evidence in [@dhcp.Silent, Occupied, Inconclusive] {
    let server = engine(capacity=3)
    let first = checking(server.begin(10UL, discover(1)))
    let middle = checking(server.begin(11UL, discover(2)))
    let last = checking(server.begin(11UL, discover(3)))
    let action = middle.finish(12UL, evidence)
    assert_false(first.current())
    assert_false(middle.current())
    assert_true(last.current())
    match evidence {
      Silent => assert_eq(answer(action, now=12UL).yiaddr, pool.first + 1U)
      Occupied => {
        assert_eq(server.snapshot().unwrap().conflicts, [
          { address: pool.first + 1U, expires_at: 612UL, },
        ])
        assert_eq(
          answer(checking(action).finish(12UL, Silent), now=12UL).yiaddr,
          pool.first,
        )
      }
      Inconclusive => assert_true(action is Done(None))
    }
    assert_true(middle.finish(12UL, Silent) is Done(None))
    assert_eq(
      answer(last.finish(12UL, Silent), now=12UL).yiaddr,
      pool.first + 2U,
    )
  }
}
