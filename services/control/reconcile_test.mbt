///|
async test "repair events require observed drift and independent readback" {
  for
    (after, expected) in [
      (@model.Condition::Ready, @model.EventKind::Recovered),
      (Unknown, Unknown),
      (TimedOut, Unknown),
      (Drifted, Failed),
    ] {
    let events : Array[@model.EventKind] = []
    let mut status : @model.Condition = Drifted
    let c = @control.Reconciler(observe=(_ : Unit) => status, repair=_ => {
      assert_eq(events, [Missing, Repairing])
      status = after
    })
    assert_eq(c.poll((), record=event => events.push(event)), Some(after))
    assert_eq(events, [Missing, Repairing, expected])
    status = Ready
    c.invalidate()
    assert_eq(c.poll((), record=event => events.push(event)), Some(Ready))
    assert_eq(events.length(), 3)
  }
  let events : Array[@model.EventKind] = []
  let failed = @control.Reconciler(observe=(_ : Unit) => Drifted, repair=_ => {
    fail("private-error")
  })
  assert_eq(failed.poll((), record=event => events.push(event)), Some(Unknown))
  assert_eq(events, [Missing, Repairing, Unknown])
}

///|
async test "unknown observations never authorize writes, drift converges and stays stable" {
  let now = Ref(0L)
  let reachable = Ref(false)
  let applied = Ref(0)
  let writes = Ref(0)
  let controller = @control.Reconciler(
    observe=desired => {
      if !reachable.val {
        Unknown
      } else if desired == applied.val {
        Ready
      } else {
        Drifted
      }
    },
    repair=desired => {
      writes.val += 1
      applied.val = desired
    },
    interval_ms=100,
    clock_ms=() => now.val,
  )
  assert_eq(controller.check(1), Unknown)
  assert_eq(writes.val, 0)
  reachable.val = true
  now.val = 100L
  assert_eq(controller.check(1), Ready)
  assert_eq(writes.val, 1)
  now.val = 200L
  assert_eq(controller.check(1), Ready)
  assert_eq(writes.val, 1)
  applied.val = 0
  now.val = 300L
  assert_eq(controller.check(1), Ready)
  assert_eq(writes.val, 2)
  assert_eq(controller.repairs(), 2UL)
  controller.invalidate()
  assert_eq(controller.check(2), Ready)
  assert_eq(applied.val, 2)
}

///|
async test "writing without effect cannot report success and retries are bounded" {
  let now = Ref(0L)
  let attempts = Ref(0)
  let controller = @control.Reconciler(
    observe=(_ : Unit) => Drifted,
    repair=_ => attempts.val += 1,
    clock_ms=() => now.val,
  )
  for delay in [2000L, 4000L, 8000L, 16000L, 30000L, 30000L] {
    let old = attempts.val
    assert_eq(controller.check(()), Drifted)
    now.val += delay - 1L
    assert_eq(controller.check(()), Drifted)
    assert_eq(attempts.val, old + 1)
    assert_eq(controller.repairs(), 0UL)
    now.val += 1L
  }
}

///|
async test "a failed probe cannot issue a repair" {
  let writes = Ref(0)
  let controller = @control.Reconciler(
    observe=(_ : Unit) => fail("unavailable"),
    repair=_ => writes.val += 1,
  )
  assert_eq(controller.check(()), Unknown)
  assert_eq(writes.val, 0)
}

///|
async test "a later healthy observation does not credit an unverified repair" {
  let now = Ref(0L)
  let mut condition : @model.Condition = Drifted
  let mut starts = 0
  let controller = @control.Reconciler(
    observe=(_ : Unit) => condition,
    repair=_ => {
      starts += 1
      condition = TimedOut
    },
    clock_ms=() => now.val,
  )
  let events : Array[@model.EventKind] = []
  async fn poll() -> @model.Condition? {
    controller.poll((), record=kind => events.push(kind))
  }
  assert_eq(poll(), Some(TimedOut))
  assert_eq(controller.repairs(), 0UL)
  now.val = 1999L
  assert_eq(poll(), None)
  now.val = 2000L
  assert_eq(poll(), Some(TimedOut))
  condition = Ready
  now.val = 5999L
  assert_eq(poll(), None)
  assert_eq(events, [Missing, Repairing, Unknown])
  now.val = 6000L
  assert_eq(poll(), Some(Ready))
  assert_eq(starts, 1)
  assert_eq(controller.repairs(), 0UL)
  assert_eq(events, [Missing, Repairing, Unknown, Recovered])
  // Recovery resets both the next probe and the retry after another miss.
  condition = Drifted
  now.val = 7999L
  assert_eq(poll(), None)
  now.val = 8000L
  assert_eq(poll(), Some(TimedOut))
  assert_eq(starts, 2)
  now.val = 9999L
  assert_eq(poll(), None)
  now.val = 10000L
  assert_eq(poll(), Some(TimedOut))
  assert_eq(starts, 2)
  // A disabled resource ends this incident. Re-enabling it is not recovery.
  condition = Disabled
  now.val = 14000L
  assert_eq(poll(), Some(Disabled))
  condition = Ready
  now.val = 16000L
  assert_eq(poll(), Some(Ready))
  assert_eq(events, [
    Missing,
    Repairing,
    Unknown,
    Recovered,
    Missing,
    Repairing,
    Unknown,
  ])
}

///|
async test "a timeout releases the owner, and a clock reset cannot stall the next probe" {
  let now = Ref(100000L)
  let blocked = Ref(true)
  let calls = Ref(0)
  let controller = @control.Reconciler(
    observe=(_ : Unit) => {
      calls.val += 1
      if blocked.val {
        @async.sleep(5000)
      }
      Ready
    },
    repair=_ => fail("unknown never authorizes repair"),
    clock_ms=() => now.val,
    timeout_ms=50,
  )
  @async.with_timeout(2000, () => {
    @async.with_task_group(group => {
      let first = group.spawn(() => controller.check(()))
      while calls.val == 0 {
        @async.pause()
      }
      assert_eq(controller.check(()), Unknown)
      assert_eq(first.wait(), Unknown)
    })
    assert_eq(calls.val, 1)
    blocked.val = false
    now.val = 0L
    assert_eq(controller.check(()), Ready)
    assert_eq(calls.val, 2)
    assert_eq(controller.repairs(), 0UL)
  })
}
