///|
async fn main {
  match @roles.enter([Network]) {
    Callback(event) => @network.wan_callback(event)
    Service(spec) => @supervisor.run(spec)
  }
}
