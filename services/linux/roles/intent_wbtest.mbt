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

///|
test "a native DHCP session carries complete bindings and correlated observations" {
  guard Inbox::channel() is Some(channel) else { fail("socketpair failed") }
  defer channel.close()
  let plan : DhcpPlan = {
    interface: "eth0",
    address: "10.42.0.1",
    mask: "255.255.255.0",
    first: "10.42.0.20",
    last: "10.42.0.150",
    reservations: [],
  }
  let entry : @model.AddressReservation = {
    mac: "02:00:00:00:00:ab",
    address: plan.first,
  }
  let full = {
    ..plan,
    reservations: Array::make(@model.MAX_RESERVATIONS, entry),
  }
  for binding in [plan, full] {
    let msg = NativeMessage::Apply(1L, binding)
    assert_true(msg.send(channel.sender()))
    assert_eq(NativeMessage::receive(channel.fd()), msg)
    assert_true(NativeMessage::Observed(1L, 72).send(channel.fd()))
    assert_eq(NativeMessage::receive(channel.sender()), Observed(1L, 72))
  }
  full.reservations.push(entry)
  for bad in [full, { ..plan, interface: "wlan0", }, { ..plan, first: "bad", }] {
    assert_false(NativeMessage::Apply(2L, bad).send(channel.sender()))
  }
  assert_eq(NativeMessage::receive(channel.fd()), Idle)
  assert_true(NativeMessage::Disable(2L).send(channel.sender()))
  assert_eq(NativeMessage::receive(channel.fd()), Disable(2L))
  for
    invalid in [
      [3L, 1L, 1L],
      [4L, 1L, 1L],
      [4L, 1L, 1L, 4294967296L],
      [6L, 1L, 1L, 1L, 0L],
      [7L, 0L],
      [8L, 1L, 1L],
      [2L, 1L, 1L],
      [1L, 0L],
      [6L, 1L, 72L, 1L],
      [6L, 1L, 72L, 0L, 0L],
      [6L, 1L, 72L, 1L, 0xc0000201L],
      [3L, 1L, 1L, 1L, 0L, 0L, 0L, 0L],
      Array::make(73, 3L),
    ] {
    assert_true(
      send_frame(
        channel.sender(),
        FixedArray::makei(invalid.length(), i => invalid[i]),
      ),
    )
    assert_eq(NativeMessage::receive(channel.fd()), Closed)
  }
  channel.seal()
  assert_eq(NativeMessage::receive(channel.fd()), Closed)
}

///|
test "the wired DNS channel distinguishes static bindings and lease updates" {
  guard Inbox::channel() is Some(channel) else { fail("socketpair failed") }
  defer channel.close()
  let plan : DnsPlan = {
    subnet: Lan,
    interface: "eth0",
    address: "10.42.0.1",
    wan: Some("eth1"),
    resolver: Static("192.0.2.1"),
    lab: false,
  }
  for
    invalid in [
      { ..plan, subnet: Radio, },
      { ..plan, interface: "eth1", },
      { ..plan, wan: None, },
      { ..plan, resolver: LocalOnly, },
      { ..plan, lab: true, },
    ] {
    assert_false(NativeMessage::Serve(1L, invalid).send(channel.sender()))
  }
  for
    message in [
      NativeMessage::Serve(1L, plan),
      Serve(1L, { ..plan, resolver: FromLease, }),
      InstallDns(2L, 1L, 72, {
        generation: 2UL,
        pair: { primary: Some("192.0.2.1"), alternate: Some("192.0.2.2"), },
      }),
      SnapshotDns(2L),
      Resolved(2L, 72, ResolverSnapshot::fixed("192.0.2.1")),
      Resolved(3L, 72, {
        generation: 5UL,
        pair: {
          primary: Some("203.0.113.53"),
          alternate: Some("203.0.113.55"),
        },
      }),
      Resolved(4L, 72, {
        generation: 6UL,
        pair: { primary: None, alternate: None, },
      }),
      StalledDns(2L, 72),
      DisableDns(3L),
    ] {
    assert_true(message.send(channel.sender()))
    assert_eq(NativeMessage::receive(channel.fd()), message)
  }
}

///|
test "endpoint control accepts only an earlier token and a pinned child for replacement" {
  guard Inbox::channel() is Some(channel) else { fail("socketpair failed") }
  defer channel.close()
  for role in [Endpoint::Https, Clock] {
    for
      action in [
        EndpointAction::Start("10.42.0.1"),
        Inspect,
        Replace(1L, 72),
        Ready(72),
        Stop,
        Ready(0),
      ] {
      let command = NativeMessage::Endpoint(2L, role, action)
      assert_true(command.send(channel.sender()))
      assert_eq(NativeMessage::receive(channel.fd()), command)
    }
    for
      invalid in [
        EndpointAction::Replace(2L, 72),
        Replace(0L, 72),
        Replace(1L, 1),
        Ready(1),
        Start("not an address"),
      ] {
      assert_false(
        NativeMessage::Endpoint(2L, role, invalid).send(channel.sender()),
      )
    }
  }
  assert_eq(NativeMessage::receive(channel.fd()), Idle)
  for
    invalid in [
      [9L, 2L, 4L, 2L, 72L],
      [10L, 2L, 4L, 1L, 1L],
      [9L, 1L, 2L, 0L],
      [10L, 1L, 5L, 1L],
      [9L, 1L, 1L, 4294967296L],
    ] {
    assert_true(
      send_frame(
        channel.sender(),
        FixedArray::makei(invalid.length(), i => invalid[i]),
      ),
    )
    assert_eq(NativeMessage::receive(channel.fd()), Closed)
  }
}
