///|
/// Run only inside a private mount namespace with disposable /run.
async test "isolated change lease excludes another process and retains its inode" {
  if @env.get_env_var("OPENLEPUS_CONTROL_ISOLATED") != Some("1") {
    return
  }
  guard ChangeLease::acquire() is Acquired(first) else {
    fail("lease unavailable")
  }
  assert_true(ChangeLease::acquire() is Busy)
  let blocked = @process.run(
    "/usr/bin/flock",
    ["-n", "/run/lepus-change.lock", "/usr/bin/true"],
    accepted_exit_code=_ => true,
  )
  assert_eq(blocked.exit_code, 1)
  first.close()
  first.close()
  let free = @process.run(
    "/usr/bin/flock",
    ["-n", "/run/lepus-change.lock", "/usr/bin/true"],
    accepted_exit_code=_ => true,
  )
  assert_eq(free.exit_code, 0)
  guard ChangeLease::acquire() is Acquired(second) else {
    fail("lease not released")
  }
  second.close()
  // A stale non-regular replacement must be rejected and left untouched.
  @fs.remove("/run/lepus-change.lock")
  @fs.symlink("/run/lepus-change.lock", target="/etc/passwd")
  assert_true(ChangeLease::acquire() is Unavailable)
  @fs.remove("/run/lepus-change.lock")
}
