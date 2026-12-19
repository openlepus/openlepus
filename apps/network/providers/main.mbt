///|
/// Real workers share the service ELF with the controller and the manager.
/// Each process enters one role. The synthetic profiles remain separate builds.
async fn main {
  if @shell.login_requested(@env.args(), @env.get_env_var) {
    @shell.handoff_login()
    return
  }
  if command_invocation(@env.args(), @env.get_env_var)
    is Some((selector, arguments)) {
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
  @provider_runtime.run()
}
