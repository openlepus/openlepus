///|
const WIRED_APPLY_MS = 8000

///|
/// Includes the simulated station's association and DHCP exchange.
const RADIO_APPLY_MS = 25000

///|
/// Keep ownership of the last confirmed configuration while the platform
/// recovers. No newer candidate may interrupt an incomplete rollback.
async fn restore(timeout : Int32, apply : async () -> Unit) -> Unit {
  @async.retry(ExponentialDelay(initial=500, factor=2.0, maximum=30000), () => {
    @async.with_timeout(timeout, apply)
  })
}

///|
/// Only the isolated verification guest can opt into short deadlines.
/// Wired changes need time for DHCP renewal and management reconnection.
fn trial_windows(station : String?, mode : String?) -> (Int32, Int32) {
  if station == Some("verify") && mode == Some("quick") {
    (15, 6)
  } else {
    (@model.NETWORK_TRIAL_SECONDS, @model.NETWORK_TRIAL_SECONDS)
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
