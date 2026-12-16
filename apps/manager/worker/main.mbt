///|
/// Serve the same guest dashboard in every experimental executable.
/// The entry point admits the manager role before calling this adapter.
pub async fn run() -> Unit {
  @dashboard.run_guest(@metrics.collect)
}
