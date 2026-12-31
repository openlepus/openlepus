///|
test "only a LAN fixture with a positive generation can be requested" {
  let record : Intent = {
    role: Dhcp,
    subnet: Lan,
    generation: 1L,
    enabled: true,
  }
  guard Inbox::open() is Some(inbox) else { fail("socketpair failed") }
  defer inbox.close()
  for
    spec in [
      SingleInit.spec(Manager),
      FamilyInit.spec(Dns),
      Family.spec(Network),
      SingleInit.spec(Network),
    ] {
    // A host test has no admitted controller descriptor.
    assert_false(record.publish(spec))
  }
  for
    invalid in [
      { ..record, role: Network, },
      { ..record, role: Manager, },
      { ..record, generation: 0L, },
      { ..record, generation: -1L, },
    ] {
    assert_false(invalid.send(inbox.sender()))
  }
  assert_eq(inbox.receive(), Idle)
  assert_false(record.send(inbox.fd()))
  assert_eq(inbox.receive(), Idle)
}

///|
test "controller sessions are isolated, one-way and nonblocking under backpressure" {
  guard Inbox::open() is Some(first) else { fail("socketpair failed") }
  defer first.close()
  guard Inbox::open() is Some(second) else { fail("socketpair failed") }
  defer second.close()
  let update : Intent = {
    role: Dns,
    subnet: Lan,
    generation: 1L,
    enabled: false,
  }
  let mut count = 0
  for i in 1..<=65536 {
    if !{ ..update, generation: i.to_int64(), }.send(first.sender()) {
      break
    }
    count += 1
  }
  assert_true(count > 0 && count < 65536)
  assert_eq(second.receive(), Idle)
  for i in 1..<=count {
    assert_eq(first.receive(), Update({ ..update, generation: i.to_int64(), }))
  }
  assert_eq(first.receive(), Idle)
  first.seal()
  assert_eq(first.receive(), Closed)
  first.close()
  assert_eq(first.fd(), -1)
  assert_eq(first.sender(), -1)
  assert_true(update.send(second.sender()))
  assert_eq(second.receive(), Update(update))
  assert_eq(second.receive(), Idle)
}

///|
test "a malformed frame cannot select a role or a generation" {
  let frames : Array[FixedArray[Int64]] = [
    [1L, 1L],
    [1L, 1L, 1L, 2L],
    [0L, 1L, 1L],
    [3L, 42L, 1L],
    [1L, 0L, 0L],
    [2L, 1L, 2L],
  ]
  for frame in frames {
    guard Inbox::open() is Some(inbox) else { fail("socketpair failed") }
    defer inbox.close()
    assert_true(send_frame(inbox.sender(), frame))
    assert_eq(inbox.receive(), Closed)
  }
}

///|
extern "C" fn duplicate_writer(fd : Int32) -> Int32 = "dup"

///|
test "a surviving writer cannot disable the next session's worker" {
  guard Inbox::open() is Some(old) else { fail("socketpair failed") }
  defer old.close()
  let writer = duplicate_writer(old.sender())
  guard writer >= 0 else { fail("dup failed") }
  defer ignore(@linux.close_fd(writer))
  old.seal()
  let stale : Intent = {
    role: Dhcp,
    subnet: Lan,
    generation: 2L,
    enabled: false,
  }
  assert_true(stale.send(writer))
  old.close()
  guard Inbox::open() is Some(next) else { fail("socketpair failed") }
  defer next.close()
  let enable = { ..stale, generation: 1L, enabled: true, }
  assert_true(enable.send(next.sender()))
  assert_false(stale.send(writer))
  assert_eq(next.receive(), Update(enable))
  assert_eq(next.receive(), Idle)
}
