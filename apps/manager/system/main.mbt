///|
async fn main {
  guard @roles.enter([Manager]) is Service(_) else { fail("manager required") }
  @worker.run()
}
