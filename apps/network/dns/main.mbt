///|
async fn main {
  let Service(spec) = @roles.enter([Dns])
  @fixture.run(spec)
}
