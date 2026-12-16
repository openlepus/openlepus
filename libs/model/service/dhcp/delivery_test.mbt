///|
test "an offer keeps its original duration and original selection window" {
  let server = engine()
  let first = { ..discover(1), lease_seconds: Some(8U), }
  let fresh = server.prepare(10UL, first).unwrap()
  let offer = fresh.at(11UL).unwrap()
  assert_eq(offer.lease_seconds, Some(8U))
  let retry = server.prepare(69UL, first).unwrap()
  assert_eq(retry.at(69UL), Some(offer))
  assert_eq(retry.at(70UL), None)
  assert_eq(fresh.at(69UL), None)
}

///|
test "existing offers and DISCOVER replays cannot extend a binding" {
  let server = engine()
  let first = { ..discover(1), lease_seconds: Some(8U), }
  ignore(bind(server, first, 10UL))
  let later = { ..first, xid: 2U, lease_seconds: None, }
  let pending = server.prepare(11UL, later).unwrap()
  let replay = server.prepare(11UL, first).unwrap()
  for response in [pending, replay] {
    assert_eq(response.at(12UL).unwrap().lease_seconds, Some(6U))
    assert_eq(response.at(17UL).unwrap().lease_seconds, Some(1U))
    assert_eq(response.at(18UL), None)
  }
  assert_eq(server.snapshot().unwrap().leases[0].expires_at, 18UL)
}

///|
test "a pending reply is scoped to one revision, clock and generation" {
  let server = engine()
  let first = discover(1)
  let pending = server.prepare(10UL, first).unwrap()
  let ack = server.prepare(10UL, selecting(first, pool.first)).unwrap()
  assert_eq(pending.at(10UL), None)
  assert_true(ack.at(15UL) is Some(_))
  assert_eq(ack.at(14UL), None)
  let retry = server.prepare(16UL, selecting(first, pool.first)).unwrap()
  let replacement = server.replace(pool, 16UL).unwrap()
  assert_eq(retry.at(16UL), None)
  let another = replacement.prepare(16UL, discover(2)).unwrap()
  replacement.stop()
  assert_eq(another.at(16UL), None)
}
