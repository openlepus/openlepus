///|
async fn main {
  match @env.args() {
    [_] => @worker.run()
    [_, "https", ..] => @worker.run_https()
    _ => @env.exit(64)
  }
}
