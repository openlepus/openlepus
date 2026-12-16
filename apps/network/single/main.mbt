///|
async fn main {
  match @roles.enter([Network, Manager, Dhcp, Dns]) {
    Callback(event) => @network.wan_callback(event)
    Service(spec) =>
      match spec.role {
        Network => @supervisor.run(spec)
        Manager => @worker.run()
        Dhcp | Dns => @fixture.run(spec)
      }
  }
}
