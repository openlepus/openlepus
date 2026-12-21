///|
async fn main {
  match @env.args() {
    [_] => @dashboard.run_guest(@metrics.collect)
    [_, @roles.HTTPD, ..] => @httpd.run()
    _ => @env.exit(64)
  }
}
