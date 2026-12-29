///|
test "capture waits for the cloned body independently of the original reader" {
  let window = @js.from_entries([])
  install_observations(window)
  fn observed(name : String) -> Bool {
    window._call(name, []).cast()
  }
  assert_false(observed("ackCaptured"))
  // A wrong or empty body must still reach the caller's exact text assertion.
  window["ackBody"] = @js.any("")
  assert_true(observed("ackCaptured"))
  assert_false(observed("ackWasRead"))
  window["ackRead"] = @js.any(true)
  assert_true(observed("ackWasRead"))
}
