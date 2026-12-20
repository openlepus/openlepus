///|
/// Board services enter only through generated hard links. A miss is final.
pub async fn dispatch_services(
  dispatch : async (String, Array[String], (String, Array[String]) -> Bool) -> Int32?,
) -> Unit {
  let raw = @env.args()
  guard direct_selector(raw, @env.get_env_var) is Some((selector, arguments)) &&
    dispatch(selector, arguments, (name, args) => {
      service_candidate(name, args, raw, @env.get_env_var)
    })
    is Some(code) else {
    @env.exit(64)
  }
  if code != 0 {
    @env.exit(code)
  }
}

///|
/// The single-layout lab still launches prefixed services.
pub async fn run() -> Unit {
  if @roles.httpd_requested() {
    return @httpd.run()
  }
  match @roles.enter_provider([Network, Manager, Dhcp, Dns, Ntp]) {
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
