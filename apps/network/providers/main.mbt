///|
/// Real workers share the service ELF with the controller and the manager.
/// Each process enters one role. The synthetic profiles remain separate builds.
async fn main {
  if command_invocation(@env.args(), @env.get_env_var)
    is Some((selector, arguments)) {
    if selector is ("lsh" | "-lsh") &&
      !@shell.configure_catalog(@shell_commands.names, (name, args) => {
        @shell_commands.dispatch(name, args, (_, _) => false)
      }) {
      @env.exit(64)
    }
    // Service handlers still perform complete role admission before I/O.
    if @maintenance.dispatch(selector, arguments, (name, args) => {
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
