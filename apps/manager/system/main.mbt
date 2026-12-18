///|
async fn main {
  if @env.args() is [_, "https", ..] {
    return @worker.run_https()
  }
  guard @roles.enter([Manager]) is Service(_) else { fail("manager required") }
  @worker.run()
}
