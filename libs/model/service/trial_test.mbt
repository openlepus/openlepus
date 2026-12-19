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
  assert_eq(pending.decide(29, confirmed=false), Keep)
  assert_eq(pending.decide(29, confirmed=true), Persist("candidate"))
  assert_eq(pending.decide(30, confirmed=true), Restore("saved"))
  assert_eq(pending.decide(31, confirmed=false), Restore("saved"))
}
