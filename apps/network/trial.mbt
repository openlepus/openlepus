///|
/// Only the isolated verification guest can opt into short deadlines.
/// Wired changes need time for DHCP renewal and management reconnection.
fn trial_windows(station : String?, mode : String?) -> (Int32, Int32) {
  if station == Some("verify") && mode == Some("quick") {
    (15, 6)
  } else {
    (30, 30)
  }
}

///|
test "short trial windows require both verification and quick mode" {
  assert_eq(trial_windows(None, None), (30, 30))
  assert_eq(trial_windows(None, Some("quick")), (30, 30))
  assert_eq(trial_windows(Some("verify"), None), (30, 30))
  assert_eq(trial_windows(Some("verify"), Some("other")), (30, 30))
  assert_eq(trial_windows(Some("verify"), Some("quick")), (15, 6))
}
