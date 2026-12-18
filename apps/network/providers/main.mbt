///|
/// Real workers share the service ELF with the controller and the manager.
/// Each process enters one role. The synthetic profiles remain separate builds.
async fn main {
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
