///|
test "only reaping the exact PID releases the slot, including after repeated kills" {
  let initial = @service.Child::initial(30L)
  assert_false(initial.due(29L))
  assert_eq(initial.spawned(42, 29L).pid(), 0)
  assert_true(initial.due(30L))
  for pid in [-12, 0, 1, 2, 2147483647] {
    let running = initial.spawned(pid, 30L)
    if pid <= 1 {
      assert_eq(running.pid(), 0)
      assert_false(running.due(2029L))
      assert_true(running.due(2030L))
      continue
    }
    let stopped = running.request(Retire, 31L)
    let killed = stopped.after_kill(2031L)
    for child in [running, stopped, killed, killed.after_kill(4031L)] {
      assert_false(child.due(10000L))
      assert_eq(child.spawned(21, 10000L).pid(), pid)
      assert_eq(child.reaped(21, 10000L).pid(), pid)
      assert_eq(child.reaped(pid, 10000L).pid(), 0)
    }
    assert_true(
      killed.request(Reboot, 3000L).reaped(pid, 3000L) is Shutdown(Retire),
    )
  }
}

///|
test "retry timestamps fit up to the last full eight-second budget" {
  let last = 0x7fffffffffffffffL - 8000L
  let child = @service.Child::initial(last - 6000L)
    .spawned(-1, last - 6000L)
    .spawned(-1, last - 4000L)
    .spawned(-1, last)
  assert_false(child.due(0x7ffffffffffffffeL))
  assert_true(child.due(0x7fffffffffffffffL))
}

///|
test "a recent checkpoint needs its original process and a nonfuture clock" {
  let end = 0xffffffffffffffffUL
  for now in [10UL, end] {
    assert_false(@service.control_current(now - 10UL, now, same_owner=true))
    assert_true(@service.control_current(now - 9UL, now, same_owner=true))
    assert_false(@service.control_current(now, now, same_owner=false))
    assert_true(@service.control_current(now, now, same_owner=true))
  }
  assert_false(@service.control_current(end, 0UL, same_owner=true))
}
