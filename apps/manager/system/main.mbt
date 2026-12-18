///|
async fn main {
  if @roles.httpd_requested() {
    return @httpd.run()
  }
  guard @roles.enter([Manager]) is Service(_) else { fail("manager required") }
  @worker.run()
}
