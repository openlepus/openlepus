///|
fn host_worker() -> Worker {
  Worker::new({
    executable: "/bin/sleep",
    role: Some("20"),
    no_new_privs: true,
  })
}

///|
async test "generation changes wait for the exact old child and coalesce while it exits" {
  let worker = host_worker()
  defer (if worker.pid() > 1 { ignore(stop_test_child(worker.pid())) })
  assert_eq(worker.poll(0L, ready=true), -1)
  assert_false(worker.select(0L, true, 1L))
  assert_true(worker.select(1L, true, 1L))
  assert_eq(worker.poll(2L, ready=false), -1)
  assert_eq(worker.pid(), 0)
  assert_eq(worker.poll(3L, ready=true), -1)
  let first = worker.pid()
  guard first > 1 else { fail("first generation missing") }
  check_child(first, "20", restricted=true)
  assert_false(worker.select(1L, false, 4L))
  assert_eq(worker.poll(4L, ready=true), -1)
  assert_true(worker.select(2L, true, 5L))
  assert_true(worker.select(3L, false, 6L))
  assert_true(worker.select(4L, true, 7L))
  worker.reaped(first + 1, 8L)
  assert_eq(worker.poll(9L, ready=true), 1996)
  assert_eq(worker.pid(), first)
  assert_eq(stop_test_child(first), first)
  worker.reaped(first, 10L)
  assert_eq(worker.pid(), 0)
  assert_eq(worker.poll(11L, ready=true), -1)
  let second = worker.pid()
  guard second > 1 && second != first else { fail("replacement missing") }
  check_child(second, "20", restricted=true)
  assert_false(worker.select(3L, false, 12L))
  worker.reaped(first, 12L)
  assert_eq(worker.pid(), second)
  assert_eq(worker.poll(13L, ready=true), -1)
}

///|
async test "an exited worker retries only while its controller and generation remain active" {
  let worker = host_worker()
  defer (if worker.pid() > 1 { ignore(stop_test_child(worker.pid())) })
  assert_true(worker.select(1L, true, 0L))
  assert_eq(worker.poll(0L, ready=true), -1)
  for i in 0..<2 {
    let pid = worker.pid()
    guard pid > 1 else { fail("worker missing") }
    check_child(pid, "20", restricted=true)
    assert_eq(stop_test_child(pid), pid)
    let now = 1L + i.to_int64() * 2100L
    worker.reaped(pid, now)
    assert_eq(worker.poll(now, ready=true), 2000 << i)
    if i == 0 {
      assert_eq(worker.poll(now + 1999L, ready=true), 1)
      assert_eq(worker.pid(), 0)
      assert_eq(worker.poll(now + 2000L, ready=true), -1)
    }
  }
  assert_true(worker.select(2L, false, 2200L))
  assert_false(worker.select(1L, true, 2201L))
  assert_false(worker.select(2L, true, 2202L))
  assert_eq(worker.poll(8000L, ready=true), -1)
  assert_eq(worker.pid(), 0)
  assert_true(worker.select(3L, true, 8100L))
  worker.retire(8101L)
  assert_false(worker.select(4L, true, 8102L))
  assert_eq(worker.poll(10000L, ready=true), -1)
  assert_eq(worker.pid(), 0)
}

///|
test "shutdown cancels a failed spawn and rejects any further generation" {
  let child = Worker::new({
    executable: "relative",
    role: Some("dnsd"),
    no_new_privs: true,
  })
  assert_true(child.select(1L, true, 0L))
  assert_eq(child.poll(0L, ready=true), 2000)
  assert_eq(child.poll(2000L, ready=true), 4000)
  child.retire(2001L)
  assert_false(child.select(2L, true, 2100L))
  assert_eq(child.poll(9000L, ready=true), -1)
  assert_eq(child.pid(), 0)
}
