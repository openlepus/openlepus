///|
async fn main {
  guard @roles.enter([Dns]) is Service(spec) else {
    fail("DNS fixture required")
  }
  @fixture.run(spec)
}
