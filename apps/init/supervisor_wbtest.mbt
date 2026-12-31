///|
test "restart leaves one bounded receipt window across wakes and worker loss" {
  let window : RestartWindow = { due: None, }
  assert_eq(window.wait(-1, 10L, trial=false), 1000)
  assert_false(window.ready(10L, requested=false, expired=false))
  assert_false(window.ready(20L, requested=true, expired=false))
  assert_eq(window.wait(-1, 20L, trial=false), 250)
  assert_eq(window.wait(2, 20L, trial=false), 2)
  assert_eq(window.wait(0, 20L, trial=false), 0)
  for i in 1..<250 {
    let now = 20L + i.to_int64()
    assert_false(window.ready(now, requested=i % 2 == 0, expired=false))
    assert_eq(window.wait(1000, now, trial=false), 250 - i)
  }
  assert_eq(window.wait(-1, 270L, trial=false), 0)
  assert_true(window.ready(270L, requested=false, expired=false))
  assert_true(window.ready(271L, requested=true, expired=false))
}

///|
test "unconfirmed boot expiry takes priority over a pending receipt" {
  let end = @model.SYSTEM_TRIAL_SECONDS.to_int64() * 1000L
  for left in [1, 249, 250, 251] {
    let window : RestartWindow = { due: None, }
    let now = end - left.to_int64()
    assert_false(window.ready(now, requested=true, expired=false))
    assert_eq(window.wait(-1, now, trial=true), left.min(250))
    assert_true(window.ready(end, requested=false, expired=true))
  }
  let window : RestartWindow = { due: None, }
  assert_eq(window.wait(-1, end, trial=true), 0)
  assert_eq(window.wait(-1, end + 1L, trial=true), 0)
  assert_eq(window.wait(-1, end + 1L, trial=false), 1000)
  assert_true(window.ready(end, requested=true, expired=true))
  assert_eq(window.due, None)
}

///|
test "reaping an adopted child leaves the service running" {
  let running : Child = Running(42, 0L, 2000L)
  let unchanged = running.reaped(43, 77L)
  assert_eq(unchanged.pid(), 42)
  assert_eq(unchanged.timeout(100L), -1)
}

///|
test "rapid exits back off up to eight seconds and stable uptime resets it" {
  let mut delay = 2000L
  for wait in [2000, 4000, 8000, 8000] {
    let running : Child = Running(42, 0L, delay)
    let next = running.reaped(42, 100L)
    assert_eq(next.pid(), 0)
    assert_eq(next.timeout(100L), wait)
    guard next is Waiting(_, backoff) else { fail("expected retry") }
    delay = backoff
  }
  let running : Child = Running(42, 0L, delay)
  assert_eq(running.reaped(42, 10000L).timeout(10000L), 2000)
}

///|
test "a single reaped owner restarts independently while manager shutdown suppresses retries" {
  let manager : Child = Running(20, 0L, 2000L)
  let owner : Child = Running(21, 0L, 2000L)
  let waiting = owner.reaped(21, 100L)
  assert_eq(manager.reaped(21, 100L).pid(), 20)
  assert_eq(manager.next_timeout(waiting, true, 1100L), 1000)
  assert_eq(manager.next_timeout(waiting, false, 1100L), -1)
  assert_eq(
    manager.request(Reboot, 1100L).next_timeout(waiting, true, 1100L),
    2000,
  )
  assert_eq(manager.reaped(20, 200L).next_timeout(waiting, true, 200L), 1900)
  assert_eq(owner.reaped(20, 200L).pid(), 21)
}

///|
test "an unexpected child exit schedules one replacement" {
  let running : Child = Running(42, 0L, 2000L)
  let waiting = running.reaped(42, 2200L)
  assert_eq(waiting.pid(), 0)
  assert_eq(waiting.timeout(2200L), 2000)
  assert_eq(waiting.timeout(4201L), 0)
}

///|
test "shutdown cancels pending retries and repeated requests do not extend the deadline" {
  let running : Child = Running(44, 0L, 2000L)
  let stopping = running.request(Reboot, 10L).request(Poweroff, 30L)
  assert_eq(stopping.timeout(30L), 1980)
  assert_true(stopping.reaped(44, 50L) is Shutdown(Reboot))
  let waiting : Child = Waiting(4000L, 2000L)
  assert_true(waiting.request(Poweroff, 100L) is Shutdown(Poweroff))
}

///|
test "shutdown waits for the remaining child and never restarts a retired PID" {
  let owner = Child::Running(24, 0L, 2000L).request(Poweroff, 20L)
  let manager = Child::Running(25, 0L, 2000L).request(Poweroff, 10L)
  assert_eq(manager.next_timeout(owner, true, 100L), 1910)
  let early = manager.reaped(25, 120L)
  assert_eq(early.next_timeout(owner, true, 120L), 1900)
  assert_eq(manager.next_timeout(owner.reaped(24, 120L), true, 120L), 1890)
  let last = owner.reaped(25, 120L).reaped(24, 130L)
  assert_true(last is Shutdown(Poweroff))
  assert_eq(early.next_timeout(last, true, 130L), 0)
  assert_true(
    last.start_due(Launch::single("/bad"), 9000L, owner=true)
    is Shutdown(Poweroff),
  )
}

///|
test "Linux child exit codes and terminating signals" {
  assert_eq(exit_status(0), 0)
  assert_eq(exit_status(127 << 8), 127)
  assert_eq(exit_status(15), 143)
  assert_eq(exit_status(11 | 0x80), 139)
}

///|
test "retiring a manager cannot launch early or override power control" {
  let old : Child = Running(30, 1L, 2000L)
  let retiring = old.request(Retire, 100L)
  let unrelated = supervised_reaped(retiring, 31, 101L, None)
  assert_eq(unrelated.pid(), 30)
  assert_false(unrelated.due(3000L))
  let killed = unrelated.after_kill(2100L)
  assert_eq(killed.pid(), 30)
  assert_true(supervised_reaped(killed, 30, 2101L, None).due(2101L))
  assert_true(
    supervised_reaped(killed, 30, 2101L, Some(Reboot)) is Shutdown(Reboot),
  )
  assert_true(
    supervised_reaped(retiring, 30, 102L, Some(Poweroff)) is Shutdown(Poweroff),
  )
}

///|
test "supervisor waits for draining children and watches the new controller immediately" {
  let mut draining = true
  let mut fd = -1
  let mut starts = 0
  let mut stops = 0
  let workers : Workers = {
    start: _ => {
      starts += 1
      fd = 7
      42
    },
    poll: _ => { fd, timeout: if draining { 25 } else { -1 }, draining, },
    reaped: (pid, _) => if pid == 31 { draining = false },
    stop: _ => {
      stops += 1
      draining = true
      fd = -1
    },
  }
  let manager : Launch = {
    executable: "/sbin/lepus",
    role: Some("manager"),
    no_new_privs: true,
  }
  let network = { ..manager, role: Some("network"), }
  let supervisor = Supervisor::new(
    manager,
    Some(network),
    Some(workers),
    native_shell=false,
  )
  supervisor.service = Waiting(1000L, 2000L)
  let blocked = supervisor.poll(100L)
  assert_eq(supervisor.timeout(blocked, 100L), 25)
  assert_eq(starts, 0)
  supervisor.reaped(31, 110L)
  let live = supervisor.poll(110L)
  assert_eq(live.fd, 7)
  assert_eq(starts, 1)
  assert_eq(supervisor.timeout(live, 110L), 890)
  // Simulate an already retiring controller. No host signal is sent.
  supervisor.owner = supervisor.owner.request(Retire, 120L)
  supervisor.stop(Poweroff, 121L)
  supervisor.stop(Reboot, 122L)
  assert_eq(stops, 1)
  supervisor.reaped(43, 130L)
  assert_eq(supervisor.owner.pid(), 42)
  supervisor.reaped(42, 140L)
  let closing = supervisor.poll(140L)
  assert_true(supervisor.finished(closing) is None)
  assert_eq(supervisor.timeout(closing, 140L), 25)
  supervisor.reaped(31, 150L)
  assert_true(supervisor.finished(supervisor.poll(150L)) is Some(Poweroff))
  assert_eq(starts, 1)
}
