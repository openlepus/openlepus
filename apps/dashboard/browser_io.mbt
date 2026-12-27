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

///|
fn plot_events(
  id : String,
  inspect_at : (Double) -> Unit,
  key : (String) -> Bool,
  hover : Bool,
) -> Unit {
  let node = @browser.by_id(id)
  let at = (e : @browser.Event) => {
    let width = node.width()
    if width > 0 {
      inspect_at(((e.x() - node.left()) / width).max(0).min(1))
    }
  }
  if hover {
    listeners.keep(node.listen("pointermove", at))
    listeners.keep(node.listen("pointerdown", at))
    listeners.keep(
      node.listen("pointerleave", e => {
        if e.pointer_type() != "touch" {
          inspect_at(-1)
        }
      }),
    )
    listeners.keep(node.listen("blur", _ => inspect_at(-1)))
  } else {
    listeners.keep(node.listen("click", at))
  }
  listeners.keep(node.listen("keydown", e => if key(e.key()) { e.prevent() }))
}
