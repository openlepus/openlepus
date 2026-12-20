///|
async fn main {
  if @roles.httpd_requested() {
    return @httpd.run()
  }
  ignore(@roles.enter([Manager]))
  @worker.run()
}
