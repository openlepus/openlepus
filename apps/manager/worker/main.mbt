///|
/// Keep the device manager independent of the wired listener.
pub async fn run() -> Unit {
  @dashboard.run_device(@metrics.collect)
}
