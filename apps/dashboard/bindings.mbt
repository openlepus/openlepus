///|
fn text(id : @ui.Element, value : String) -> Unit {
  labels.set_text(id.id(), value)
}

///|
fn attr(id : @ui.Element, key : String, value : String) -> Unit {
  @browser.set_attr(id.id(), key, value)
}

///|
fn has(id : @ui.Element) -> Bool {
  @browser.exists(id.id())
}

///|
fn on_click(id : @ui.Element, action : () -> Unit) -> Unit {
  listeners.on_click(id.id(), action)
}

///|
fn copy_text(id : @ui.Element, result : (Bool) -> Unit) -> Unit {
  requests.keep(@browser.copy(id.id(), result))
}

///|
fn value(id : @ui.Element) -> String {
  @browser.value(id.id())
}

///|
fn set_value(id : @ui.Element, value : String) -> Unit {
  @browser.set_value(id.id(), value)
}

///|
fn checked(id : @ui.Element) -> Bool {
  @browser.checked(id.id())
}

///|
fn set_checked(id : @ui.Element, value : Bool) -> Unit {
  @browser.set_checked(id.id(), value)
}

///|
fn disabled(id : @ui.Element, value : Bool) -> Unit {
  @browser.set_disabled(id.id(), value)
}

///|
fn coordinate(id : @ui.Element, axis : String, value : Double) -> Unit {
  attr(id, axis, value.to_string())
}

///|
fn focus(id : @ui.Element) -> Unit {
  @browser.focus(id.id())
}
