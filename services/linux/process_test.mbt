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
