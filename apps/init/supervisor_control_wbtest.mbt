///|
/// Run with a private tmpfs /run; never bind a supervisor socket on the host.
async test "isolated supervisor verifies admission, readiness and lease lifetime" {
  // These cases own the same socket and cannot run concurrently.
  check_admission()
  check_readiness()
  check_lease()
  check_controller_probe()
}

///|
fn check_admission() -> Unit raise {
  if @env.get_env_var("OPENLEPUS_CONTROL_ISOLATED") != Some("1") {
    return
  }
  guard SupervisorControl::open("boot-1") is Some(control) else {
    fail("supervisor endpoint unavailable")
  }
  defer control.close()
  let manager : Child = Running(20, 10L, 2000L)
  let network : Child = Running(21, 10L, 2000L)
  fn exchange(
    control : SupervisorControl,
    manager : Child,
    network : Child,
    packet : Bytes,
    now : Int64,
  ) -> Bytes raise {
    guard @profile.ControlPeer::connect_for(SupervisorControl) is Some(client) else {
      fail("supervisor connection unavailable")
    }
    defer client.close()
    guard client.send(packet) else { fail("request not sent") }
    let (same_manager, same_network) = control.poll(manager, network, now, allowed=() => {
      packet == b"snapshot" ||
      (packet.length() > 7 && packet[:7] == b"result "[:])
    })
    assert_true(same_manager is Running(20, _, _))
    assert_true(same_network is Running(21, _, _))
    guard client.receive() is ControlPacket(reply) else {
      fail("missing supervisor response")
    }
    reply
  }
  let response = exchange(control, manager, network, b"snapshot", 100L)
  let snapshot = @service.SupervisorRestartSnapshot::decode(
    @utf8.decode(response[:]),
  )
  assert_eq(snapshot.owner, "boot-1")
  assert_eq(snapshot.manager, Some(1UL))
  assert_eq(snapshot.network, Some(1UL))
  let intent : @service.SupervisorRestartIntent = {
    owner: "boot-1",
    operation: "one",
    target: Manager,
    epoch: 1UL,
  }
  assert_eq(
    exchange(control, manager, network, @utf8.encode(intent.encode()), 101L),
    b"unavailable",
  )
  assert_eq(
    exchange(
      control,
      manager,
      network,
      b"result " + @utf8.encode(intent.encode()),
      101L,
    ),
    b"unavailable",
  )
  assert_true(control.requests.pending is None)
  guard @profile.ChangeLease::acquire() is Acquired(other_process_lease) else {
    fail("change lease unavailable")
  }
  assert_eq(
    exchange(control, manager, network, @utf8.encode(intent.encode()), 101L),
    b"unavailable",
  )
  other_process_lease.close()
  assert_eq(exchange(control, manager, network, b"malformed", 102L), b"invalid")
  assert_eq(
    exchange(
      control,
      manager,
      network,
      @utf8.encode({ ..intent, owner: "old", }.encode()),
      103L,
    ),
    b"stale",
  )
  guard @profile.ControlPeer::connect_for(SupervisorControl) is Some(idle) else {
    fail("idle client unavailable")
  }
  defer idle.close()
  ignore(control.poll(manager, network, 104L, allowed=() => true))
  assert_eq(control.timeout(105L), 1999)
  ignore(control.poll(manager, network, 2104L, allowed=() => true))
  assert_eq(control.timeout(2104L), -1)
  assert_eq(exchange(control, manager, network, b"snapshot", 2105L), response)
}

///|
fn check_readiness() -> Unit raise {
  if @env.get_env_var("OPENLEPUS_CONTROL_ISOLATED") != Some("1") {
    return
  }
  guard SupervisorControl::open("boot-2") is Some(control) else {
    fail("supervisor endpoint unavailable")
  }
  defer control.close()
  let actual = @linux.process_id()
  guard actual > 1 else { fail("unexpected test process") }
  let old : Child = Running(actual + 100000, 10L, 2000L)
  let network : Child = Running(actual + 100001, 10L, 2000L)
  let request : @service.RestartRequest = {
    owner: "boot-2",
    operation: "ready-test",
    target: Manager,
    epoch: 1UL,
  }
  let (accepted, _, _) = control.requests.admit(
    request,
    old,
    network,
    safe=true,
    now=20L,
  )
  assert_eq(accepted, Accepted)
  fn notify(
    control : SupervisorControl,
    manager : Child,
    network : Child,
  ) -> Bytes raise {
    guard @profile.ControlPeer::connect_for(SupervisorControl) is Some(peer) else {
      fail("readiness peer unavailable")
    }
    defer peer.close()
    assert_true(peer.send(b"ready"))
    ignore(control.poll(manager, network, 30L, allowed=() => true))
    guard peer.receive() is ControlPacket(response) else {
      fail("missing readiness result")
    }
    response
  }
  let wrong : Child = Running(actual + 100002, 30L, 2000L)
  assert_eq(notify(control, wrong, network), b"ignored")
  let current : Child = Running(actual, 31L, 2000L)
  assert_eq(notify(control, current, network), b"confirmed")
  assert_eq(notify(control, current, network), b"confirmed")
  let (outcome, _, _) = control.requests.admit(
    request,
    current,
    network,
    safe=true,
    now=32L,
  )
  assert_eq(outcome, Finished(RestartSucceeded))
}

///|
async fn check_lease() -> Unit {
  if @env.get_env_var("OPENLEPUS_CONTROL_ISOLATED") != Some("1") {
    return
  }
  guard SupervisorControl::open("boot-3") is Some(control) else {
    fail("supervisor endpoint unavailable")
  }
  defer control.close()
  let actual = @linux.process_id()
  guard actual > 1 else { fail("unexpected test process") }
  let manager : Child = Running(actual, 10L, 2000L)
  let network : Child = Running(actual + 100001, 10L, 2000L)
  let intent : @service.SupervisorRestartIntent = {
    owner: "boot-3",
    operation: "request-1",
    target: Manager,
    epoch: 1UL,
  }
  fn submit(
    control : SupervisorControl,
    manager : Child,
    network : Child,
    intent : @service.SupervisorRestartIntent,
  ) -> (Bytes, Child) raise {
    guard @profile.ControlPeer::connect_for(SupervisorControl) is Some(peer) else {
      fail("supervisor client unavailable")
    }
    defer peer.close()
    assert_true(peer.send(@utf8.encode(intent.encode())))
    let (next, _) = control.poll(manager, network, 20L, allowed=() => true)
    guard peer.receive() is ControlPacket(reply) else {
      fail("missing response")
    }
    (reply, next)
  }
  guard @profile.ChangeLease::acquire() is Acquired(lease) else {
    fail("change lease unavailable")
  }
  let (busy, unchanged) = submit(control, manager, network, intent)
  assert_eq(busy, b"unavailable")
  assert_true(unchanged is Running(_, _, _))
  lease.close()
  let (accepted, replacing) = submit(control, manager, network, intent)
  assert_eq(accepted, b"accepted")
  guard replacing is Stopping(pid, _, Retire) else {
    fail("manager not replacing")
  }
  assert_eq(pid, actual)
  assert_true(@profile.ChangeLease::acquire() is Busy)
  let blocked = @process.run(
    "/usr/bin/flock",
    ["-n", "/run/lepus-change.lock", "/usr/bin/true"],
    accepted_exit_code=_ => true,
  )
  assert_eq(blocked.exit_code, 1)
  // Model the replacement after the original manager has disappeared.
  let replacement : Child = Running(actual, 30L, 2000L)
  guard @profile.ControlPeer::connect_for(SupervisorControl) is Some(peer) else {
    fail("readiness peer unavailable")
  }
  defer peer.close()
  assert_true(peer.send(b"ready"))
  ignore(control.poll(replacement, network, 31L, allowed=() => true))
  assert_true(peer.receive() is ControlPacket(b"confirmed"))
  guard @profile.ChangeLease::acquire() is Acquired(after_ready) else {
    fail("change lease not released after readiness")
  }
  after_ready.close()
  let free = @process.run(
    "/usr/bin/flock",
    ["-n", "/run/lepus-change.lock", "/usr/bin/true"],
    accepted_exit_code=_ => true,
  )
  assert_eq(free.exit_code, 0)
  let next = { ..intent, epoch: 2UL, operation: "second", }
  let (again, stopping) = submit(control, replacement, network, next)
  assert_eq(again, b"accepted")
  assert_eq(control.timeout(21L), 9999)
  ignore(control.poll(stopping, network, 10020L, allowed=() => true))
  assert_true(control.requests.pending is None)
  assert_eq(control.timeout(10020L), -1)
  guard @profile.ChangeLease::acquire() is Acquired(expired) else {
    fail("manager deadline leaked lock")
  }
  expired.close()
}

///|
fn check_controller_probe() -> Unit raise {
  if @env.get_env_var("OPENLEPUS_CONTROL_ISOLATED") != Some("1") {
    return
  }
  guard SupervisorControl::open("boot-4") is Some(control) else {
    fail("supervisor unavailable")
  }
  defer control.close()
  guard @profile.ControlListener::open() is Some(listener) else {
    fail("controller unavailable")
  }
  defer listener.close()
  let pid = @linux.process_id()
  let manager : Child = Running(pid + 100000, 1L, 2000L)
  let network : Child = Running(pid, 1L, 2000L)
  for mode in ["trial", "timeout", "shutdown", "ready"] {
    guard @profile.ControlPeer::connect_for(SupervisorControl) is Some(client) else {
      fail("missing client")
    }
    defer client.close()
    let request : @service.SupervisorRestartIntent = {
      owner: "boot-4",
      target: Network,
      operation: mode,
      epoch: 1UL,
    }
    assert_true(client.send(@utf8.encode(request.encode())))
    let (_, before) = control.poll(manager, network, 20L, allowed=() => true)
    assert_true(before is Running(_, _, _))
    guard listener.accept() is Some(probe) else {
      fail("missing controller probe")
    }
    defer probe.close()
    assert_true(probe.receive() is ControlPacket(b"settled"))
    assert_true(@profile.ChangeLease::acquire() is Busy)
    assert_eq(control.timeout(25L), 995)
    if mode != "timeout" {
      assert_true(
        probe.send(if mode == "trial" { b"unavailable" } else { b"settled" }),
      )
    }
    let (same, next) = control.poll(
      manager,
      network,
      if mode == "timeout" {
        1020L
      } else {
        30L
      },
      allowed=() => mode != "shutdown",
    )
    assert_true(same is Running(_, _, _))
    if mode == "ready" {
      assert_true(next is Stopping(_, _, Retire))
      assert_true(client.receive() is ControlPacket(b"accepted"))
      assert_true(@profile.ChangeLease::acquire() is Busy)
    } else {
      assert_true(next is Running(_, _, _))
      assert_true(client.receive() is ControlPacket(b"unavailable"))
      guard @profile.ChangeLease::acquire() is Acquired(free) else {
        fail("leaked controller lease")
      }
      free.close()
    }
  }
}
