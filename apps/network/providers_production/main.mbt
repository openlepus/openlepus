///|
/// Production retains service roles without linking the maintenance shell.
async fn main {
  @provider_runtime.dispatch_services(@production.dispatch)
}
