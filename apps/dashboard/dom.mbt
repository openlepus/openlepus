///|
fn dom_text(id : String, value : String) -> Unit {
  let node = @browser.by_id(id)
  node.remove_attr("data-l-0")
  node.set_text(value)
}

///|
fn text(id : @ui.Element, value : String) -> Unit {
  translations.remove(id.id())
  dom_text(id.id(), value)
}

///|
fn dom_attr(id : String, key : String, value : String) -> Unit {
  let node = @browser.by_id(id)
  if key == "aria-valuetext" {
    node.remove_attr("data-l-" + key)
  }
  node.set_attr(key, value)
}

///|
fn attr(id : @ui.Element, key : String, value : String) -> Unit {
  dom_attr(id.id(), key, value)
}

///|
fn has(id : @ui.Element) -> Bool {
  @browser.by_id(id.id()).exists()
}

///|
fn dom_on_click(id : String, action : () -> Unit) -> Unit {
  listeners.keep(@browser.by_id(id).listen("click", _ => action()))
}

///|
fn on_click(id : @ui.Element, action : () -> Unit) -> Unit {
  dom_on_click(id.id(), action)
}

///|
fn dom_copy(id : String, result : (Bool) -> Unit) -> Unit {
  requests.keep(@browser.by_id(id).copy(ok => result(ok)))
}

///|
fn copy_text(id : @ui.Element, result : (Bool) -> Unit) -> Unit {
  dom_copy(id.id(), result)
}

///|
fn value(id : @ui.Element) -> String {
  @browser.by_id(id.id()).value()
}

///|
fn dom_set_value(id : String, value : String) -> Unit {
  @browser.by_id(id).set_value(value)
}

///|
fn set_value(id : @ui.Element, value : String) -> Unit {
  dom_set_value(id.id(), value)
}

///|
fn checked(id : @ui.Element) -> Bool {
  @browser.by_id(id.id()).checked()
}

///|
fn set_checked(id : @ui.Element, value : Bool) -> Unit {
  @browser.by_id(id.id()).set_checked(value)
}

///|
fn disabled(id : @ui.Element, value : Bool) -> Unit {
  if has(id) {
    @browser.by_id(id.id()).toggle_attr("disabled", value)
  }
}

///|
fn coordinate(id : @ui.Element, axis : String, value : Double) -> Unit {
  attr(id, axis, value.to_string())
}

///|
fn trim_rows(id : String, count : Int32) -> Unit {
  @browser.by_id(id).trim(count)
}

///|
fn read_only(id : String, value : Bool) -> Unit {
  @browser.by_id(id).toggle_attr("readonly", value)
}

///|
fn focus(id : String) -> Unit {
  @browser.by_id(id).focus()
}

///|
fn append_reservation(
  list : String,
  template : String,
  mac : String,
  address : String,
  remove : String,
  action : (Int32) -> Unit,
) -> Unit {
  let parent = @browser.by_id(list)
  let index = parent.length()
  let row = @browser.by_id(template).clone_template()
  row.at("input", 0).set_attr("id", mac)
  row.at("input", 1).set_attr("id", address)
  row.find("button").set_attr("id", remove)
  if index == 0 && !parent.has_attr("data-bound") {
    parent.set_attr("data-bound", "")
    listeners.keep(
      parent.listen("click", event => {
        let button = event.target().closest("button")
        if button.exists() {
          for i in 0..<parent.length() {
            if parent.child(i).contains(button) {
              action(i)
              break
            }
          }
        }
      }),
    )
  }
  parent.append(row)
}

///|
fn write_row(
  list : String,
  template : String,
  index : Int32,
  name : String,
  address : String,
  mac : String,
  remaining : String,
) -> Unit {
  @browser.by_id(list).write_row(@browser.by_id(template), index, [
    name, address, mac, remaining,
  ])
}

///|
fn on_toggle(id : String, changed : (Bool) -> Unit) -> Unit {
  let node = @browser.by_id(id)
  listeners.keep(node.listen("toggle", _ => changed(node.has_attr("open"))))
  if node.has_attr("open") {
    changed(true)
  }
}
