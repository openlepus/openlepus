///|
test "supervisor serializes scoped replacement and retains results across manager changes" {
  guard SupervisorRequests::new("boot-1") is Some(control) else {
    fail("bad generation")
  }
  let manager : Child = Running(20, 10L, 2000L)
  let network : Child = Running(21, 10L, 2000L)
  let request : @service.RestartRequest = {
    owner: "boot-1",
    operation: "first",
    target: Manager,
    epoch: 1UL,
  }
  let (wrong_owner, _, _) = control.admit(
    { ..request, owner: "old-boot", },
    manager,
    network,
    safe=true,
    now=19L,
  )
  assert_eq(wrong_owner, Stale)
  let (wrong_epoch, _, _) = control.admit(
    { ..request, epoch: 2UL, },
    manager,
    network,
    safe=true,
    now=19L,
  )
  assert_eq(wrong_epoch, Stale)
  let (denied, unchanged, peer) = control.admit(
    request,
    manager,
    network,
    safe=false,
    now=20L,
  )
  assert_eq(denied, Unavailable)
  assert_true(unchanged is Running(20, _, _) && peer is Running(21, _, _))
  let (accepted, replacing, peer) = control.admit(
    request,
    manager,
    network,
    safe=true,
    now=30L,
  )
  assert_eq(accepted, Accepted)
  assert_true(
    replacing is Stopping(20, 2030L, Retire) && peer is Running(21, _, _),
  )
  let during = control.snapshot()
  assert_eq(during.manager, None)
  assert_eq(during.network, Some(1UL))
  assert_eq(@service.SupervisorRestartSnapshot::decode(during.encode()), during)
  let (again, _, _) = control.admit(
    request,
    replacing,
    peer,
    safe=true,
    now=31L,
  )
  assert_eq(again, Pending)
  let (busy, _, _) = control.admit(
    { ..request, operation: "second", target: Network, },
    replacing,
    peer,
    safe=true,
    now=32L,
  )
  assert_eq(busy, Busy)
  assert_false(control.complete(replacing, peer, ready=true))
  let waiting = replacing.reaped(20, 100L)
  assert_false(control.complete(waiting, peer, ready=true))
  let new_manager : Child = Running(22, 101L, 2000L)
  assert_false(control.complete(new_manager, peer, ready=false))
  assert_true(control.complete(new_manager, peer, ready=true))
  let (result, _, _) = control.admit(
    request,
    new_manager,
    peer,
    safe=true,
    now=102L,
  )
  assert_eq(result, Finished(RestartSucceeded))
  let (stale, _, _) = control.admit(
    { ..request, operation: "third", },
    new_manager,
    peer,
    safe=true,
    now=103L,
  )
  assert_eq(stale, Stale)
  assert_eq(control.epoch(Manager), Some(2UL))
  assert_eq(control.epoch(Network), Some(1UL))
}

///|
test "supervisor refuses unsupported roles and records shutdown failure" {
  guard SupervisorRequests::new("boot-2") is Some(control) else {
    fail("bad generation")
  }
  let manager : Child = Running(30, 10L, 2000L)
  let network : Child = Running(31, 10L, 2000L)
  let request : @service.RestartRequest = {
    owner: "boot-2",
    operation: "network",
    target: Network,
    epoch: 1UL,
  }
  let (unsupported, _, _) = control.admit(
    { ..request, target: LanDns, },
    manager,
    network,
    safe=true,
    now=20L,
  )
  assert_eq(unsupported, Unavailable)
  let (accepted, peer, replacing) = control.admit(
    request,
    manager,
    network,
    safe=true,
    now=21L,
  )
  assert_eq(accepted, Accepted)
  assert_true(peer is Running(30, _, _) && replacing is Stopping(31, _, Retire))
  let shutdown = replacing.request(Poweroff, 22L)
  assert_false(control.complete(peer, shutdown, ready=true))
  assert_true(control.fail())
  assert_false(control.fail())
  let (result, _, _) = control.admit(
    request,
    peer,
    shutdown,
    safe=false,
    now=23L,
  )
  assert_eq(result, Finished(RestartFailed))
}

///|
test "only the exact replacement child can confirm readiness" {
  guard SupervisorRequests::new("boot-3") is Some(control) else {
    fail("bad generation")
  }
  let manager : Child = Running(40, 10L, 2000L)
  let network : Child = Running(41, 10L, 2000L)
  let request : @service.RestartRequest = {
    owner: "boot-3",
    operation: "manager",
    target: Manager,
    epoch: 1UL,
  }
  let (accepted, replacing, peer) = control.admit(
    request,
    manager,
    network,
    safe=true,
    now=20L,
  )
  assert_eq(accepted, Accepted)
  assert_false(control.complete_from_peer(replacing, peer, 40))
  let fresh : Child = Running(42, 30L, 2000L)
  assert_false(control.complete_from_peer(fresh, peer, 40))
  assert_false(control.complete_from_peer(fresh, peer, 41))
  assert_false(control.complete_from_peer(fresh, peer, -1))
  assert_true(control.complete_from_peer(fresh, peer, 42))
  assert_false(control.complete_from_peer(fresh, peer, 42))
  let (result, _, _) = control.admit(request, fresh, peer, safe=true, now=31L)
  assert_eq(result, Finished(RestartSucceeded))
}
