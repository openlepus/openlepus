///|
let requests : @browser.Scope = @browser.Scope::new()

///|
let listeners : @browser.Scope = @browser.Scope::new()

///|
let feed_scope : @browser.Scope = @browser.Scope::new()

///|
let timers : Map[String, @browser.Resource] = Map([])

///|
fn cancel_timer(name : String) -> Unit {
  if timers.get(name) is Some(r) {
    r.release()
    timers.remove(name)
  }
}
