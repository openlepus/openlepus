///|
test "only an ordered completion can release a durable edit" {
  let changed = @rules.checkpoint(true, true, true, false)
  assert_true(changed is Save)
  let synced = @rules.complete(changed, Synced)
  assert_true(synced is Report)
  let ready = @rules.complete(synced, Reported)
  assert_true(ready is Ready)
  assert_true(@rules.complete(changed, Reported) is Blocked)
  assert_true(@rules.complete(synced, Synced) is Blocked)
  assert_true(@rules.complete(ready, Reported) is Blocked)
  for event in [@rules.Cancelled, Failed, TimedOut, Replaced, Stale] {
    for phase in [changed, synced, ready] {
      let stopped = @rules.complete(phase, event)
      assert_true(stopped is Blocked)
      let late = @rules.complete(stopped, Synced)
      assert_true(late is Blocked)
      assert_true(@rules.complete(late, Reported) is Blocked)
    }
  }
  assert_true(@rules.checkpoint(true, true, false, true) is Report)
  assert_true(@rules.checkpoint(true, true, false, false) is Ready)
  assert_true(@rules.checkpoint(true, false, false, false) is Blocked)
  assert_true(@rules.checkpoint(false, true, true, true) is Blocked)
}

///|
test "elapsed time cannot be recovered from a new boot's wall clock" {
  let last = 0xffffffff00000000UL
  for saved in [0UL, 1UL, last] {
    assert_eq(@rules.restore_base(true, saved, last), Some(saved))
    assert_eq(@rules.restore_base(false, saved, 0UL), Some(0UL))
    for limit in [600UL, 3600UL] {
      for remaining in [0UL, 1UL, limit] {
        let deadline = saved + remaining
        assert_true(@rules.storable(saved, deadline, limit))
        let word = @rules.archive_seconds(saved, deadline).to_uint16()
        assert_eq(@rules.restored_deadline(saved, word.to_uint64()), deadline)
        assert_eq(@rules.restored_deadline(0UL, word.to_uint64()), remaining)
      }
      assert_false(@rules.storable(saved, saved + limit + 1UL, limit))
    }
  }
  assert_false(@rules.storable(1UL, 0UL, 3600UL))
  assert_eq(@rules.restore_base(true, last, last - 1UL), None)
  assert_eq(@rules.restore_base(false, last + 1UL, 0UL), None)
  assert_eq(@rules.restore_base(true, last + 1UL, last + 1UL), None)
}
