///|
async fn main {
  guard @roles.enter([Dhcp]) is Service(spec) else {
    fail("DHCP fixture required")
  }
  @fixture.run(spec)
}
