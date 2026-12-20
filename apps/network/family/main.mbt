///|
async fn main {
  match @roles.enter([Network, Dhcp, Dns]) {
    Service(spec) =>
      match spec.role {
        Network => @supervisor.run(spec)
        Dhcp | Dns => @fixture.run(spec)
        Manager | Ntp => fail("network family required")
      }
  }
}
