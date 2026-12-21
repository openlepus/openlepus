///|
async test "foreground retirement checks identity and reaps even a stopped child" {
  @async.with_task_group(group => {
    let slot = ForegroundSlot::new()
    let child = @process.spawn(
      group,
      "/bin/sleep",
      ["20"],
      no_wait=true,
      cancel_handler=@process.hard_cancel(),
    )
    let peer = @process.spawn(
      group,
      "/bin/sleep",
      ["20"],
      no_wait=true,
      cancel_handler=@process.hard_cancel(),
    )
    slot.started(child)
    assert_eq(slot.available(false), None)
    assert_eq(slot.available(true), Some(1UL))
    let refused = try {
      slot.retire(() => Some(peer.pid))
      false
    } catch {
      _ => true
    }
    assert_true(refused)
    assert_true(child.try_wait() is None)
    guard @linux.Process::open(child.pid) is Some(handle) else {
      fail("missing child")
    }
    defer handle.close()
    assert_true(handle.send(Pause))
    slot.retire(() => Some(child.pid))
    assert_true(child.try_wait() is Some(_))
    assert_eq(slot.available(true), None)
    assert_true(peer.try_wait() is None)
    slot.started(peer)
    assert_eq(slot.available(true), Some(2UL))
    slot.retire(() => Some(peer.pid))
  })
}
