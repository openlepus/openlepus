///|
/// The development image uses its own generated command catalog while each
/// service remains a separately admitted process.
async fn main {
  if @provider_runtime.direct_selector(@env.args(), @env.get_env_var)
    is Some((selector, arguments)) {
    if selector is ("lsh" | "-lsh") &&
      !@shell.configure_catalog(@shell_commands.names, (name, args) => {
        @shell_commands.dispatch(name, args, (_, _) => false)
      }) {
      @env.exit(64)
    }
    if @development.dispatch(selector, arguments, (name, args) => {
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
  }
  if @diagnostics.dispatch_legacy(@env.args(), @env.get_env_var) is Some(code) {
    @env.exit(code)
  }
  @provider_runtime.run()
}
