///|
// Emulate the admitted controller on the other end of a real socketpair.
#borrow(frame)
extern "C" fn write_packet(
  fd : Int32,
  frame : FixedArray[Int64],
  size : UInt64,
) -> Int64 = "write"

///|
fn post(fd : Int32, frame : FixedArray[Int64]) -> Bool {
  frame.length() == 3 && write_packet(fd, frame, 24UL) == 24L
}

///|
fn test_session() -> Session raise {
  guard @profile.Inbox::open() is Some(inbox) else { fail("socketpair failed") }
  // Deliberately invalid host launches make an accidental spawn observable
  // as a retry deadline without ever invoking a platform executable.
  let worker : @init.Launch = {
    executable: "relative",
    role: Some("dhcpd"),
    no_new_privs: true,
  }
  {
    owner: 72,
    inbox,
    dhcp: @init.Worker::new(worker),
    dns: @init.Worker::new({ ..worker, role: Some("dnsd"), }),
  }
}

///|
test "PID 1 drains bounded batches before acting on the newest generation" {
  let session = test_session()
  defer session.inbox.close()
  let sender = session.inbox.sender()
  assert_eq(session.poll(0L).timeout, -1)
  for generation in 1..<=16 {
    assert_true(post(sender, [1L, generation.to_int64(), 1L]))
  }
  assert_true(post(sender, [1L, 17L, 0L]))
  assert_true(post(sender, [1L, 16L, 1L]))
  assert_eq(session.poll(1L).timeout, 0)
  assert_eq(session.poll(2L).timeout, -1)
  assert_eq(session.poll(3000L).timeout, -1)
  assert_eq(session.dhcp.pid(), 0)
  assert_true(post(sender, [2L, 1L, 1L]))
  assert_eq(session.poll(4000L).timeout, 2000)
  assert_true(post(sender, [1L, 18L, 1L]))
  assert_true(post(sender, [2L, 2L, 0L]))
  assert_eq(session.poll(4500L).timeout, 2000)
  session.reaped(71, 4600L)
  assert_eq(session.poll(4600L).timeout, 1900)
  session.reaped(72, 4700L)
  let end = session.poll(8000L)
  assert_false(end.draining)
  assert_eq(end.timeout, -1)
  assert_eq(end.fd, -1)
}

///|
test "controller EOF, reaping and shutdown invalidate even an unread enable" {
  for event in ["EOF", "reap", "shutdown"] {
    let session = test_session()
    defer session.inbox.close()
    assert_true(post(session.inbox.sender(), [2L, 4L, 1L]))
    match event {
      "EOF" => session.inbox.seal()
      "reap" => session.reaped(72, 1L)
      _ => session.retire(1L)
    }
    let watch = session.poll(2L)
    assert_eq(watch.fd, -1)
    assert_eq(watch.timeout, -1)
    assert_false(watch.draining)
    assert_false(session.dns.select(5L, true, 3L))
    assert_eq(session.dns.poll(10000L, ready=true), -1)
  }
}

///|
test "a queued native disable wins before any launch or acknowledgement" {
  guard @profile.Inbox::channel() is Some(channel) else {
    fail("socketpair failed")
  }
  defer channel.close()
  let slot = NativeSession::new()
  slot.controller = Some(channel)
  let binding : @profile.DhcpPlan = {
    interface: "eth0",
    address: "10.42.0.1",
    mask: "255.255.255.0",
    first: "10.42.0.20",
    last: "10.42.0.150",
    reservations: [],
  }
  for i in 1..<=16 {
    assert_true(
      @profile.NativeMessage::Apply(i.to_int64(), binding).send(
        channel.sender(),
      ),
    )
  }
  assert_true(@profile.NativeMessage::Disable(17L).send(channel.sender()))
  assert_true(
    @profile.NativeMessage::Apply(16L, binding).send(channel.sender()),
  )
  assert_eq(slot.poll(0L).timeout, 0)
  assert_eq(slot.dhcp.worker.pid(), 0)
  assert_eq(@profile.NativeMessage::receive(channel.sender()), Idle)
  assert_eq(slot.poll(1L).timeout, -1)
  assert_eq(@profile.NativeMessage::receive(channel.sender()), Observed(17L, 0))
  assert_eq(slot.dhcp.worker.pid(), 0)
  assert_true(
    @profile.NativeMessage::Apply(18L, binding).send(channel.sender()),
  )
  channel.seal()
  assert_eq(slot.poll(2L).fd, -1)
  assert_eq(slot.dhcp.worker.pid(), 0)
}

///|
test "DNS takeover requires the current readback from the intended worker" {
  let slot = NativeSlot::new(Dns)
  let plan : @profile.DnsPlan = {
    subnet: Lan,
    interface: "eth0",
    address: "10.42.0.1",
    lab: false,
    resolver: Static("192.0.2.1"),
    wan: Some("eth1"),
  }
  slot.binding = Some(Serve(1L, plan))
  slot.sequence = 2L
  let current = @profile.ResolverSnapshot::fixed("192.0.2.1")
  assert_true(slot.verified(72, Resolved(2L, 72, current)))
  for
    reply in [
      @profile.NativeMessage::Resolved(1L, 72, current),
      Resolved(2L, 73, current),
      Resolved(2L, 72, @profile.ResolverSnapshot::fixed("192.0.2.2")),
      Resolved(2L, 72, { ..current, generation: 2UL, }),
      Resolved(2L, 72, {
        ..current,
        pair: { ..current.pair, alternate: Some("192.0.2.2"), },
      }),
      Resolved(2L, 72, { ..current, pair: { primary: None, alternate: None, }, }),
      Observed(1L, 72),
      Idle,
      Closed,
    ] {
    assert_false(slot.verified(72, reply))
  }
}

///|
test "a blocked controller cannot hold up the supervisor or redirect a reply" {
  let session = NativeSession::new()
  guard @profile.Inbox::channel() is Some(channel) else {
    fail("socketpair failed")
  }
  defer channel.close()
  session.controller = Some(channel)
  // Fill only PID 1's outgoing queue. Incoming stop orders must still drain.
  let reply = @profile.NativeMessage::Endpoint(1L, Https, Ready(0))
  let mut sent = 0
  for _ in 0..<65536 {
    if !reply.send(channel.fd()) {
      break
    }
    sent += 1
  }
  assert_true(sent > 0 && sent < 65536)
  assert_true(
    @profile.NativeMessage::Endpoint(2L, Https, Stop).send(channel.sender()),
  )
  let watch = session.poll(1L)
  assert_eq(watch.fd, -1)
  assert_eq(watch.timeout, 0)
  assert_false(watch.draining)
  assert_true(session.controller is None)
  for slot in session.slots {
    assert_true(slot.pending is None)
    assert_eq(slot.worker.pid(), 0)
  }
}

///|
test "only the selected endpoint can confirm its own private launch" {
  let session = NativeSession::new()
  let slot = session.https
  slot.binding = Some(Endpoint(1L, Https, Start("10.42.0.1")))
  assert_true(slot.verified(72, Endpoint(1L, Https, Ready(72))))
  for
    reply in [
      @profile.NativeMessage::Endpoint(1L, Clock, Ready(72)),
      Endpoint(2L, Https, Ready(72)),
      Endpoint(1L, Https, Ready(73)),
      Observed(1L, 72),
    ] {
    assert_false(slot.verified(72, reply))
  }
}
