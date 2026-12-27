///|
fn dom_text(id : String, value : String) -> Unit = "browser" "text"

///|
fn text(id : @ui.Element, value : String) -> Unit {
  translations.remove(id.id())
  dom_text(id.id(), value)
}

///|
fn dom_attr(id : String, key : String, value : String) -> Unit = "browser" "attr"

///|
fn attr(id : @ui.Element, key : String, value : String) -> Unit {
  dom_attr(id.id(), key, value)
}

///|
fn has(id : @ui.Element) -> Bool {
  @browser.has(id.id())
}

///|
fn dom_on_click(id : String, action : FuncRef[() -> Unit]) -> Unit = "browser" "onClick"

///|
fn on_click(id : @ui.Element, action : FuncRef[() -> Unit]) -> Unit {
  dom_on_click(id.id(), action)
}

///|
fn dom_copy(id : String, result : FuncRef[(Bool) -> Unit]) -> Unit {
  requests.keep(@browser.copy(id, ok => result(ok)))
}

///|
fn copy_text(id : @ui.Element, result : FuncRef[(Bool) -> Unit]) -> Unit {
  dom_copy(id.id(), result)
}

///|
fn value(id : @ui.Element) -> String {
  @browser.value(id.id())
}

///|
fn dom_set_value(id : String, value : String) -> Unit = "browser" "setValue"

///|
fn set_value(id : @ui.Element, value : String) -> Unit {
  dom_set_value(id.id(), value)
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
  @browser.disabled(id.id(), value)
}

///|
fn coordinate(id : @ui.Element, axis : String, value : Double) -> Unit {
  attr(id, axis, value.to_string())
}

///|
fn trim_rows(id : String, count : Int32) -> Unit = "browser" "trimRows"

///|
fn read_only(id : String, value : Bool) -> Unit = "browser" "readOnly"

///|
fn focus(id : String) -> Unit = "browser" "focus"

///|
fn append_reservation(
  list : String,
  template : String,
  mac : String,
  address : String,
  remove : String,
  action : FuncRef[(Int32) -> Unit],
) -> Unit = "browser" "appendReservation"

///|
fn write_row(
  list : String,
  template : String,
  index : Int32,
  name : String,
  address : String,
  mac : String,
  remaining : String,
) -> Unit = "browser" "writeRow"

///|
fn on_toggle(id : String, changed : FuncRef[(Bool) -> Unit]) -> Unit = "browser" "onToggle"
