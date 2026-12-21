///|
/// Reproducer for the unresolved reservation guard. Run with --include-skipped.
#skip
test "a changed MAC cannot withdraw the reserved owner's in-flight check" {
  let ip = pool.last
  let server = engine()
    .replace(pool, 0UL, reservations=[reserve(1, ip)])
    .unwrap()
  let owner = { ..discover(1), client_id: Some(b"\x00owner"), }
  let check = checking(server.begin(0UL, owner))
  let other = {
    ..selecting(owner, ip),
    chaddr: discover(2).chaddr,
    server_id: Some(0xc0000202U),
  }
  assert_true(server.begin(0UL, other) is Done(None))
  assert_true(check.current())
  assert_eq(answer(check.finish(0UL, Silent), now=0UL).yiaddr, ip)
}

///|
test "reservation controls before and after a successful check" {
  let ip = pool.last
  let server = engine()
    .replace(pool, 0UL, reservations=[reserve(1, ip)])
    .unwrap()
  let owner = { ..discover(1), client_id: Some(b"\x00owner"), }
  let withdraw = { ..selecting(owner, ip), server_id: Some(0xc0000202U), }
  let check = checking(server.begin(0UL, owner))
  assert_true(server.begin(0UL, withdraw) is Done(None))
  assert_false(check.current())
  let retry = checking(server.begin(0UL, owner))
  assert_true(check.finish(0UL, Silent) is Done(None))
  assert_eq(answer(retry.finish(0UL, Silent), now=0UL).yiaddr, ip)
  let other = { ..withdraw, chaddr: discover(2).chaddr, }
  assert_true(server.begin(0UL, other) is Done(None))
  assert_eq(answer(server.begin(0UL, selecting(owner, ip)), now=0UL).kind, Ack)
}
