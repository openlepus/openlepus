///|
async test "a missing PID is distinct from an invalid or truncated sample" {
  let dir = @fs.tmpdir(prefix="lepus-census")
  defer @fs.remove(dir, recursive=true)
  let path = dir + "/pid"
  assert_eq(@proc.pidfile(path), 0)
  for
    data in [
      "", "1", "02", "2x", "23\n\n", "23\u0000", "2147483648", "1234567890\n2",
    ] {
    @fs.write_text(path, data)
    assert_eq(@proc.pidfile(path), -1)
  }
  for data in ["123", "123\n"] {
    @fs.write_text(path, data)
    assert_eq(@proc.pidfile(path), 123)
  }
  assert_eq(@proc.read(path, 4), None)
  assert_eq(@proc.file_size(path), 4L)
  assert_eq(@proc.read(path, 5), Some(b"123\n"))
}

///|
test "proc fields preserve zero, missing metrics and KiB" {
  assert_eq(@proc.field("Pss:\t0 kB\n", "Pss:"), 0L)
  assert_eq(@proc.field("SwapPss: 1 kB\nPss:\t91 kB\n", "Pss:"), 91L)
  for bad in ["SwapPss: 1 kB\n", "Pss: 1a\n", "Pss: 9223372036854775809\n"] {
    assert_eq(@proc.field(bad, "Pss:"), -1L)
  }
}

///|
test "argv requires a final NUL and preserves empty arguments" {
  assert_eq(@proc.args(b"exec\x00one\x00\x00"), Some(["exec", "one", ""]))
  assert_eq(@proc.args(b"exec\x00one"), None)
}

///|
test "sample the current process without following the observed executable path" {
  let pid = @proc.self()
  assert_true(@proc.pids().contains(pid))
  assert_true(
    @proc.stat(pid) is Some({ parent, ticks, .. }) && parent > 0 && ticks >= 0,
  )
  assert_true(@proc.exe(pid) is Some(_))
  assert_eq(@proc.inode(@proc.path(pid, "exe")), @proc.inode("/proc/self/exe"))
}
