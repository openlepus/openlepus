///|
test "the receiver accepts exactly the producer's baseline rules and fails closed on unsolicited restoration" {
  for baseline in [false, true] {
    for restored in [false, true] {
      let full = @service.needs_snapshot(baseline, restored)
      assert_eq(full, !baseline || restored)
      assert_eq(
        @service.reading_plan(snapshot=true, baseline~, restored~),
        Replace,
      )
      let delta = @service.reading_plan(snapshot=false, baseline~, restored~)
      assert_eq(
        delta,
        if !baseline {
          Reconnect
        } else if restored {
          Refresh
        } else {
          Merge
        },
      )
    }
  }
  for restricted in [true, false] {
    assert_eq(@service.control_scope(false, restricted), ReadOnly)
  }
  assert_eq(@service.control_scope(true, true), RetryOnly)
  assert_eq(@service.control_scope(true, false), Current)
}

///|
test "a revision must be the successor even at the unsigned boundary" {
  let maximum = 0xffffffffffffffffUL
  let revisions = [0UL, 1UL, 2UL, maximum - 1UL, maximum]
  for previous in revisions {
    for incoming in revisions {
      assert_eq(
        @service.next_revision(previous, incoming),
        previous != maximum && incoming == previous + 1UL,
      )
    }
  }
}
