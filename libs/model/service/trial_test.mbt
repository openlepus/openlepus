///|
test "the effective intent is stable until a matching confirmation or expiration" {
  let stable = @service.Trial::settled("saved")
  assert_eq(stable.status(), ("saved", 0))
  assert_eq(stable.decide(100, confirmed=true), Keep)
  let pending = stable.begin("candidate", deadline=30, trial_id="one")
  assert_eq(pending.id(), Some("one"))
  assert_eq(stable.id(), None)
  assert_eq(pending.status(), ("candidate", 30))
  assert_eq(pending.decide(29, confirmed=false), Keep)
  assert_eq(pending.decide(29, confirmed=true), Persist("candidate"))
  assert_eq(pending.decide(30, confirmed=true), Restore("saved"))
  assert_eq(pending.decide(31, confirmed=false), Restore("saved"))
}

///|
test "a retry never consumes another confirmation after rename" {
  let initial = @service.Trial::settled(10)
  assert_true(initial.can_begin(writable=true))
  assert_false(initial.can_begin(writable=false))
  let pending = initial.begin(20, deadline=30, trial_id="first")
  assert_false(pending.can_begin(writable=true))
  assert_eq(pending.saved(), 10)
  for remaining in [-1L, 0L, 1L, 30000L, 30001L] {
    let delayed = remaining == 1L || remaining == 30000L
    for replaced in [false, true] {
      assert_eq(initial.work(remaining, restoring=false, replaced~), Wait)
      assert_eq(
        pending.work(remaining, restoring=true, replaced~),
        if delayed {
          Wait
        } else {
          Rollback
        },
      )
      assert_eq(
        pending.work(remaining, restoring=false, replaced~),
        if delayed {
          Wait
        } else if replaced {
          Synchronize
        } else {
          Check
        },
      )
    }
  }
  let restored = @service.Trial::settled(pending.saved())
  assert_eq(restored.id(), None)
  assert_eq(restored.status(), (10, 0))
  let again = restored.begin(30, deadline=30, trial_id="second")
  assert_eq(again.id(), Some("second"))
  assert_eq(again.saved(), 10)
}

///|
test "a readable primary cannot displace a surviving backup" {
  assert_eq(@service.recovery_record(previous=false, primary=false), Missing)
  assert_eq(@service.recovery_record(previous=false, primary=true), Primary)
  for primary in [false, true] {
    assert_eq(@service.recovery_record(previous=true, primary~), Previous)
  }
}

///|
test "failed save, expired confirmation and restore retry keep the original anchor" {
  let initial = @service.Trial::settled(10)
  let active = initial.begin(20, deadline=30, trial_id="a")
  assert_eq(active.decide(29, confirmed=true), Persist(20))
  let retry = active.complete(Incomplete)
  assert_eq(retry.status(), (20, 30))
  assert_eq(retry.id(), Some("a"))
  assert_eq(retry.decide(30, confirmed=true), Restore(10))
  let failed = retry.complete(Incomplete)
  assert_eq(failed.decide(31, confirmed=false), Restore(10))
  let done = failed.complete(Restored)
  assert_eq(done.status(), (10, 0))
  assert_eq(done.id(), None)
  assert_eq(done.complete(Saved).status(), (10, 0))
  assert_eq(active.complete(Saved).status(), (20, 0))
}
