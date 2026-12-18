///|
async fn main {
  match @env.args() {
    [_] => @worker.run()
    [_, @roles.HTTPD, ..] => @httpd.run()
    _ => @env.exit(64)
  }
}
