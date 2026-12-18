///|
/// Serve the same loopback dashboard in every Linux image.
pub async fn run() -> Unit {
  @dashboard.run_guest(@metrics.collect)
}
