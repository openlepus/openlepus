///|
async fn main {
  guard @roles.enter([Manager]) is Service(_) else { fail("manager required") }
  @dashboard.run_guest(@metrics.collect)
}
