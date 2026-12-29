///|
test "trial admission and persistence boundaries" {
  assert_eq(@plug.trial_state(false, true, true), 0)
  assert_eq(@plug.trial_state(true, false, false), 1)
  assert_eq(@plug.trial_state(true, false, true), 2)
  assert_eq(@plug.trial_state(true, true, false), 3)
  assert_false(@plug.trial_accept(2, true, -1L))
  assert_false(@plug.trial_accept(2, false, 0L))
  assert_true(@plug.trial_accept(2, true, 299999999L))
  assert_false(@plug.trial_accept(2, true, 300000000L))
  assert_false(@plug.trial_accept(3, true, 1L))
  assert_false(@plug.trial_confirmed(2, true, false, true))
  assert_false(@plug.trial_confirmed(2, true, true, false))
  assert_true(@plug.trial_confirmed(2, true, true, true))
}
