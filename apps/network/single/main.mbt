///|
async fn main {
  if @roles.httpd_requested() {
    return @httpd.run()
  }
  match @roles.enter([Network, Manager, Dhcp, Dns]) {
    Callback(event) => @network.wan_callback(event)
    Service(spec) =>
      match spec.role {
        Network => @supervisor.run(spec)
        Manager => @worker.run()
        Dhcp | Dns => @fixture.run(spec)
        Ntp => fail("clock owner requires the provider image")
      }
  }
}
