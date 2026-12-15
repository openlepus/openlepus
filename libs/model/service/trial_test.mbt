///|
test "the effective intent is stable until a matching confirmation or expiration" {
  let stable : @service.Trial[String] = Confirmed("saved")
  assert_eq(stable.status(), ("saved", 0))
  assert_eq(stable.decide(100, confirmed=true), Keep)
  let pending : @service.Trial[String] = Pending(
    "candidate",
    saved="saved",
    deadline=30,
    trial_id="one",
  )
  assert_eq(pending.id(), Some("one"))
  assert_eq(stable.id(), None)
  assert_eq(pending.status(), ("candidate", 30))
  for now in 0..<=60 {
    for confirm in [false, true] {
      assert_eq(
        pending.decide(now, confirmed=confirm),
        if now >= 30 {
          Restore("saved")
        } else if confirm {
          Persist("candidate")
        } else {
          Keep
        },
      )
    }
  }
}
