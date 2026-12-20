///|
async fn main {
  match @roles.enter([Network]) {
    Service(spec) => @supervisor.run(spec)
  }
}
