///|
/// Legacy BusyBox serial rescue keeps prefixed diagnostics without lsh.
async fn main {
  if @diagnostics.dispatch_legacy(@env.args(), @env.get_env_var) is Some(code) {
    @env.exit(code)
  }
  @provider_runtime.dispatch_services(@production.dispatch)
}
