///|
/// Real workers share the service ELF with the controller and the manager.
/// Each process enters one role. The synthetic profiles remain separate builds.
async fn main {
  if @shell.login_requested(@env.args(), @env.get_env_var) {
    @shell.handoff_login()
    return
  }
  // Only the shell entry uses the maintenance catalog until the other
  // commands and their admission rules have migrated.
  if @shell.requested(@env.args(), @env.get_env_var) &&
    command_invocation(@env.args(), @env.get_env_var)
    is Some((selector, arguments)) {
    // Service aliases are denied here until their identity, parent, privilege
    // and role-lock admission has migrated to the generated entry point.
    if @maintenance.dispatch(selector, arguments, (_, _) => false) is Some(code) {
      if code != 0 {
        @env.exit(code)
      }
      return
    }
  }
  @provider_runtime.run()
}
