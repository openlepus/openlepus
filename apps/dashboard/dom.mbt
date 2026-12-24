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
fn dom_has(id : String) -> Bool = "browser" "has"

///|
fn has(id : @ui.Element) -> Bool {
  dom_has(id.id())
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
fn dom_value(id : String) -> String = "browser" "value"

///|
fn value(id : @ui.Element) -> String {
  dom_value(id.id())
}

///|
fn dom_set_value(id : String, value : String) -> Unit = "browser" "setValue"

///|
fn set_value(id : @ui.Element, value : String) -> Unit {
  dom_set_value(id.id(), value)
}

///|
fn dom_checked(id : String) -> Bool = "browser" "checked"

///|
fn checked(id : @ui.Element) -> Bool {
  dom_checked(id.id())
}

///|
fn dom_set_checked(id : String, value : Bool) -> Unit = "browser" "setChecked"

///|
fn set_checked(id : @ui.Element, value : Bool) -> Unit {
  dom_set_checked(id.id(), value)
}

///|
fn dom_disabled(id : String, value : Bool) -> Unit = "browser" "disabled"

///|
fn disabled(id : @ui.Element, value : Bool) -> Unit {
  dom_disabled(id.id(), value)
}

///|
fn dom_percent(id : String, property : String, value : Double) -> Unit = "browser" "percentStyle"

///|
fn percent_style(id : @ui.Element, property : String, value : Double) -> Unit {
  dom_percent(id.id(), property, value)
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
