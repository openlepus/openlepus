///|
/// Serve the same loopback dashboard in every Linux image.
pub async fn run() -> Unit {
  @dashboard.run_guest(@metrics.collect)
}

///|
/// The network owner runs this role in a different process of the same ELF.
pub async fn run_https() -> Unit {
  let (address, drop_privileges) = @roles.enter_https()
  @https.run(address, drop_privileges)
}
