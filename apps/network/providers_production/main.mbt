///|
/// Production retains service roles without linking the maintenance shell.
async fn main {
  if @provider_runtime.direct_selector(@env.args(), @env.get_env_var)
    is Some((selector, arguments)) &&
    @production.dispatch(selector, arguments, (name, args) => {
      @provider_runtime.service_candidate(
        name,
        args,
        @env.args(),
        @env.get_env_var,
      )
    })
    is Some(code) {
    if code != 0 {
      @env.exit(code)
    }
    return
  }
  @provider_runtime.run()
}
