///|
/// Real workers share the service ELF with the controller and the manager.
/// Each process enters one role. The synthetic profiles remain separate builds.
async fn main {
  if @shell.login_requested(@env.args(), @env.get_env_var) {
    @shell.handoff_login()
    return
  }
  if @shell.requested(@env.args(), @env.get_env_var) {
    @shell.run()
    return
  }
  if @diagnostics.select(@env.args(), @env.get_env_var) is Some(command) {
    @diagnostics.run(command) catch {
      err if @async.is_being_cancelled() => raise err
      @diagnostics.NoReply(target) => {
        println("No reply from \{target}")
        @env.exit(1)
      }
      err => {
        println("Diagnostic unavailable: \{err}")
        @env.exit(1)
      }
    }
    return
  }
  if @roles.httpd_requested() {
    return @httpd.run()
  }
  match @roles.enter_provider([Network, Manager, Dhcp, Dns, Ntp]) {
    Callback(event) => @network.wan_callback(event)
    Service(spec) =>
      match spec.role {
        Network => @network.run_controller(_ => ())
        Manager => @worker.run()
        Dhcp => @dhcpd.run(@env.args()[1:].to_owned())
        Dns => @dnsd.run(@env.args()[1:].to_owned())
        Ntp => @ntpd.run(@env.args()[1:].to_owned())
      }
  }
}
