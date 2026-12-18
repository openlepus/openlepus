///|
test "unsafe PIDs are refused and a vanished service has no handle" {
  for pid in [-1, 0, 1] {
    try @linux.Process::open(pid) catch {
      _ => ()
    } noraise {
      _ => fail("invalid PID")
    }
  }
  assert_true(@linux.Process::open(2147483647) is None)
}

///|
test "Linux clocks and raw descriptors keep their native conventions" {
  assert_true(@linux.process_id() > 0)
  assert_eq(@linux.close_fd(-1), -1)
  for clock in [@linux.BootTime, @linux.Monotonic] {
    let before = clock.milliseconds()
    assert_true(before >= 0L && clock.milliseconds() >= before)
  }
}
