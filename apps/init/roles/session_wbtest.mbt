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

///|
test "leased forwarding requires current ownership and is withdrawn before takeover" {
  let session = NativeSession::new()
  guard @profile.Inbox::channel() is Some(network) &&
    @profile.Inbox::channel() is Some(worker) else {
    fail("socketpair failed")
  }
  defer worker.close()
  session.controller = Some(network)
  let slot = session.dns
  let pid = 2147483647
  let plan : @profile.DnsPlan = {
    subnet: Lan,
    interface: "eth0",
    address: "10.42.0.1",
    lab: false,
    resolver: FromLease,
    wan: Some("eth1"),
  }
  slot.select(1L, Some(Serve(1L, plan)), 0L)
  ignore(slot.worker.poll(0L, ready=true, start=_ => pid))
  slot.child = Some(worker)
  slot.sequence = 1L
  slot.recovery_due = 1500L
  assert_true(
    @profile.NativeMessage::Resolved(1L, pid, withdrawn(1UL)).send(
      worker.sender(),
    ),
  )
  ignore(session.poll(1L))
  assert_eq(
    @profile.NativeMessage::receive(network.sender()),
    Resolved(1L, pid, withdrawn(1UL)),
  )
  let next : @profile.ResolverSnapshot = {
    generation: 2UL,
    pair: { primary: Some("192.0.2.1"), alternate: Some("192.0.2.2"), },
  }
  for
    request in [
      @profile.NativeMessage::InstallDns(2L, 1L, pid - 1, next),
      InstallDns(2L, 1L, pid, { ..next, generation: 3UL, }),
      InstallDns(3L, 2L, pid, next),
    ] {
    assert_true(request.send(network.sender()))
    ignore(session.poll(2L))
    assert_eq(slot.sequence, 1L)
    assert_eq(@profile.NativeMessage::receive(network.sender()), Idle)
  }
  assert_true(
    @profile.NativeMessage::InstallDns(2L, 1L, pid, next).send(network.sender()),
  )
  ignore(session.poll(3L))
  assert_eq(@profile.NativeMessage::receive(network.sender()), Idle)
  assert_false(slot.verified(pid, Resolved(2L, pid, withdrawn(2UL))))
  assert_true(
    @profile.NativeMessage::Resolved(2L, pid, next).send(worker.sender()),
  )
  ignore(session.poll(4L))
  assert_eq(
    @profile.NativeMessage::receive(network.sender()),
    Resolved(2L, pid, next),
  )
  session.disconnect(5L)
  let wait = session.poll(6L)
  assert_true(wait.draining && wait.timeout == 20)
  assert_false(slot.verified(pid, Resolved(3L, pid, next)))
  assert_true(
    @profile.NativeMessage::Resolved(3L, pid, withdrawn(3UL)).send(
      worker.sender(),
    ),
  )
  let held = session.poll(7L)
  assert_false(held.draining)
  assert_eq(held.timeout, 9998)
  assert_eq(slot.worker.pid(), pid)
  guard @profile.Inbox::channel() is Some(successor) else {
    fail("socketpair failed")
  }
  defer successor.close()
  slot.worker = slot.worker.successor()
  slot.generation = 0L
  slot.acknowledged = 0L
  session.controller = Some(successor)
  assert_true(@profile.NativeMessage::Serve(1L, plan).send(successor.sender()))
  ignore(session.poll(8L))
  assert_eq(@profile.NativeMessage::receive(successor.sender()), Idle)
  assert_true(
    @profile.NativeMessage::Resolved(4L, pid, withdrawn(3UL)).send(
      worker.sender(),
    ),
  )
  ignore(session.poll(9L))
  assert_eq(
    @profile.NativeMessage::receive(successor.sender()),
    Resolved(1L, pid, withdrawn(3UL)),
  )
}

///|
#borrow(bytes)
extern "C" fn post_time(fd : Int32, bytes : Bytes, count : UInt64) -> Int64 = "write"

///|
test "only the pinned clock installs sources and withdrawal precedes takeover" {
  guard @profile.Inbox::channel() is Some(controller) &&
    @profile.Inbox::channel() is Some(clock) else {
    fail("missing socketpair")
  }
  defer clock.close()
  let session = NativeSession::new()
  session.controller = Some(controller)
  let slot = session.clock
  let pid = 2147483647
  slot.select(1L, Some(Endpoint(1L, Clock, Start("10.42.0.1"))), 0L)
  ignore(slot.worker.poll(0L, ready=true, start=_ => pid))
  slot.child = Some(clock)
  slot.recovery_due = 1500L
  let ready = @profile.NativeMessage::Endpoint(1L, Clock, Ready(pid))
  assert_true(ready.send(clock.sender()))
  ignore(session.poll(1L))
  assert_eq(@profile.NativeMessage::receive(controller.sender()), ready)
  let addresses = ["192.0.2.1", "192.0.2.2"]
  let apply = @profile.EndpointAction::SetTime(1L, pid, addresses)
  assert_false(
    @profile.NativeMessage::Endpoint(2L, Https, apply).send(controller.sender()),
  )
  for
    update in [
      @profile.EndpointAction::SetTime(2L, pid, addresses),
      SetTime(1L, pid - 1, addresses),
    ] {
    assert_true(
      @profile.NativeMessage::Endpoint(3L, Clock, update).send(
        controller.sender(),
      ),
    )
  }
  ignore(session.poll(2L))
  assert_true(slot.sources is None)
  assert_true(
    @profile.NativeMessage::Endpoint(2L, Clock, apply).send(controller.sender()),
  )
  ignore(session.poll(3L))
  assert_eq(@profile.NativeMessage::receive(controller.sender()), Idle)
  fn installed(set : @profile.TimeSources) -> Unit raise {
    let bytes = set.installed(pid)
    assert_eq(
      post_time(clock.sender(), bytes, bytes.length().to_uint64()),
      bytes.length().to_int64(),
    )
  }
  installed({ revision: 1UL, addresses, })
  ignore(session.poll(4L))
  assert_eq(
    @profile.NativeMessage::receive(controller.sender()),
    Endpoint(2L, Clock, Ready(pid)),
  )
  session.disconnect(5L)
  assert_true(session.poll(6L).draining)
  installed({ revision: 2UL, addresses: [], })
  let held = session.poll(7L)
  assert_false(held.draining)
  assert_eq(held.timeout, 9998)
  assert_eq(slot.worker.pid(), pid)
}
