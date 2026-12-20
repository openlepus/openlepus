///|
async fn main {
  let Service(spec) = @roles.enter([Dhcp])
  @fixture.run(spec)
}
