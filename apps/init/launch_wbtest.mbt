///|
// Wait only for the child launched by this test. PID 1 itself uses
// waitpid(-1, WNOHANG) because it must also collect adopted children.
#borrow(status)
extern "C" fn wait_for_child(
  pid : Int32,
  status : FixedArray[Int32],
  options : Int32,
) -> Int32 = "waitpid"

///|
fn stop_test_child(pid : Int32) -> Int32 {
  signal(pid, Kill)
  wait_for_child(pid, [0], 0)
}

///|
async fn check_child(pid : Int32, role : String, restricted~ : Bool) -> Unit {
  let root = "/proc/\{pid}"
  let expected = "/bin/sleep\u0000" + role + "\u0000"
  // fork returns before exec. Observe the new argv first.
  @async.with_timeout(3000, () => {
    while proc_text(@utf8.encode(root + "/cmdline\u0000")) != expected {
      @async.sleep(5)
    }
  })
  let status = proc_text(@utf8.encode(root + "/status\u0000"))
  let inherited = proc_text(b"/proc/self/status\x00").contains("NoNewPrivs:\t1")
  let value = if restricted || inherited { "1" } else { "0" }
  assert_true(status.contains("NoNewPrivs:\t" + value + "\n"))
}

///|
async test "the same executable keeps a distinct argument and privilege policy for each child across retries" {
  // Two durations serve as distinct argv[1] values for one host executable.
  let first : Launch = {
    executable: "/bin/sleep",
    role: Some("20"),
    no_new_privs: true,
  }
  let second = { ..first, role: Some("21"), no_new_privs: false, }
  let ready = Child::initial(0L)
  let owner = ready.start_due(first, 0L, owner=true)
  let original = owner.pid()
  guard original > 1 else { fail("owner did not start") }
  let mut collected = false
  defer (if !collected { ignore(stop_test_child(original)) })
  let peer = ready.start_due(second, 0L, owner=false)
  guard peer.pid() > 1 && peer.pid() != original else { fail("missing peer") }
  defer ignore(stop_test_child(peer.pid()))
  check_child(original, "20", restricted=true)
  check_child(peer.pid(), "21", restricted=false)
  assert_eq(owner.start_due(first, 100L, owner=true).pid(), original)
  guard @linux.Process::open(original) is Some(handle) else {
    fail("missing owner")
  }
  defer handle.close()
  assert_eq(stop_test_child(original), original)
  collected = true
  // A shutdown request can race with the original instance exiting.
  assert_false(handle.send(Terminate))
  let pending = owner.reaped(original, 100L)
  assert_eq(pending.start_due(first, 2099L, owner=true).pid(), 0)
  let restarted = pending.start_due(first, 2100L, owner=true)
  guard restarted.pid() > 1 else { fail("missing replacement") }
  defer ignore(stop_test_child(restarted.pid()))
  check_child(restarted.pid(), "20", restricted=true)
  assert_eq(restarted.reaped(original, 2200L).pid(), restarted.pid())
  assert_eq(peer.reaped(original, 2200L).pid(), peer.pid())
  check_child(peer.pid(), "21", restricted=false)
}

///|
test "an invalid launch cannot silently change role or executable" {
  let single = Launch::single("/bin/true")
  for
    spec in [
      { ..single, executable: "relative", },
      { ..single, executable: "/bin/true\u0000x", },
      { ..single, role: Some(""), },
      { ..single, role: Some("dhcp\u0000dns"), },
    ] {
    assert_true(spec.spawn() < 0)
  }
}

///|
async test "only the designated controller retains a sender across exec" {
  guard @profile.Inbox::open() is Some(inbox) else { fail("socketpair failed") }
  defer inbox.close()
  let launch : Launch = {
    executable: "/bin/sleep",
    role: Some("20"),
    no_new_privs: true,
  }
  let owner = launch.spawn(sender=inbox.sender())
  guard owner > 1 else { fail("controller missing") }
  let mut reaped = false
  defer (if !reaped { ignore(stop_test_child(owner)) })
  let peer = launch.spawn()
  guard peer > 1 else { fail("manager missing") }
  defer ignore(stop_test_child(peer))
  inbox.seal()
  check_child(owner, "20", restricted=true)
  check_child(peer, "20", restricted=true)
  assert_eq(inbox.receive(), Idle)
  assert_eq(stop_test_child(owner), owner)
  reaped = true
  assert_eq(read_input([b'\x00'], 0, false, inbox.fd(), -1), 0)
  assert_eq(inbox.receive(), Closed)
  check_child(peer, "20", restricted=true)
}

///|
test "supervisor waits on both control descriptors without consuming either" {
  guard @profile.Inbox::open() is Some(inbox) &&
    @profile.Inbox::open() is Some(control) else {
    fail("socketpairs unavailable")
  }
  defer inbox.close()
  defer control.close()
  let frame = b"control"
  assert_eq(write_file(control.sender(), frame, frame.length().to_int64()), 7L)
  let before = monotonic_ms()
  assert_eq(read_input([b'\x00'], 1000, false, inbox.fd(), control.fd()), 0)
  assert_true(monotonic_ms() - before < 750L)
  // The waiting primitive must leave the frame for the actual protocol.
  assert_true(control.receive() is Closed)
}

///|
async test "a suspended role stays owned until forced shutdown is reaped" {
  let launch : Launch = {
    executable: "/bin/sleep",
    role: Some("20"),
    no_new_privs: true,
  }
  let child = Child::initial(0L).start_due(launch, 0L, owner=true)
  let pid = child.pid()
  guard pid > 1 else { fail("child did not start") }
  let mut reaped = false
  defer (if !reaped { ignore(stop_test_child(pid)) })
  check_child(pid, "20", restricted=true)
  signal(pid, Pause)
  let status : FixedArray[Int32] = [0]
  async fn wait_status(options : Int32) -> Unit {
    @async.with_timeout(3000, () => {
      for ;; {
        let result = wait_for_child(pid, status, options)
        if result == pid {
          reaped = (status[0] & 255) != 127
          return
        }
        guard result == 0 else { fail("waitpid failed") }
        @async.sleep(5)
      }
    })
  }
  // WNOHANG | WUNTRACED distinguishes a suspended child from an exit.
  wait_status(3)
  assert_eq(status[0] & 255, 127)
  let stopping = child.stop(Reboot, 100L)
  assert_eq(stopping.escalate(2099L).pid(), pid)
  assert_eq(stopping.start_due(launch, 2099L, owner=true).pid(), pid)
  let killed = stopping.escalate(2100L)
  assert_eq(killed.pid(), pid)
  wait_status(1)
  assert_eq(exit_status(status[0]), 137)
  assert_true(killed.reaped(pid, 2110L) is Shutdown(Reboot))
}
