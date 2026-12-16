///|
test "reaping an adopted child leaves the service running" {
  let running : Service = Running(42, 0L, INITIAL_DELAY_MS)
  let unchanged = running.reaped(43, 77L)
  assert_eq(unchanged.pid(), 42)
  assert_eq(unchanged.timeout(100L), -1)
}

///|
test "rapid exits back off up to eight seconds and stable uptime resets it" {
  let mut delay = INITIAL_DELAY_MS
  for wait in [2000, 4000, 8000, 8000] {
    let running : Service = Running(42, 0L, delay)
    let next = running.reaped(42, 100L)
    assert_eq(next.pid(), 0)
    assert_eq(next.timeout(100L), wait)
    guard next is Waiting(_, backoff) else { fail("expected retry") }
    delay = backoff
  }
  let running : Service = Running(42, 0L, delay)
  assert_eq(running.reaped(42, 10000L).timeout(10000L), INITIAL_DELAY_MS)
}

///|
test "a single reaped owner restarts independently while manager shutdown suppresses retries" {
  let manager : Service = Running(20, 0L, INITIAL_DELAY_MS)
  let owner : Service = Running(21, 0L, INITIAL_DELAY_MS)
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
  let running : Service = Running(42, 0L, INITIAL_DELAY_MS)
  let waiting = running.reaped(42, 2200L)
  assert_eq(waiting.pid(), 0)
  assert_eq(waiting.timeout(2200L), 2000)
  assert_eq(waiting.timeout(4201L), 0)
}

///|
test "shutdown cancels pending retries and repeated requests do not extend the deadline" {
  let running : Service = Running(44, 0L, INITIAL_DELAY_MS)
  let stopping = running.request(Reboot, 10L).request(Poweroff, 30L)
  assert_eq(stopping.timeout(30L), 1980)
  assert_true(stopping.reaped(44, 50L) is Shutdown(Reboot))
  let waiting : Service = Waiting(4000L, INITIAL_DELAY_MS)
  assert_true(waiting.request(Poweroff, 100L) is Shutdown(Poweroff))
}

///|
test "shutdown waits for the remaining child and never restarts a retired PID" {
  let owner = Service::Running(24, 0L, INITIAL_DELAY_MS).request(Poweroff, 20L)
  let manager = Service::Running(25, 0L, INITIAL_DELAY_MS).request(
    Poweroff,
    10L,
  )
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
