///|
fn text(id : String, value : String) -> Unit {
  @browser.by_id(id).set_text(value)
}

///|
fn mount_transfer() -> Unit {
  @transfer.bind("/upload", on_busy=busy => text("busy", busy.to_string()))
}

///|
fn main {
  let scope = @browser.Scope::new()
  scope.keep(
    @browser.by_id("name").listen("input", _ => {
      text("result", @browser.by_id("name").value())
    }),
  )
  scope.keep(
    @browser.by_id("checkbox").listen("change", _ => {
      text("result", @browser.by_id("checkbox").checked().to_string())
    }),
  )
  scope.keep(
    @browser.by_id("name")
    .parent()
    .listen("submit", event => {
      event.prevent()
      text("result", "submitted " + @browser.by_id("name").value())
    }),
  )
  ignore(
    @browser.by_id("arm").listen("click", _ => {
      scope.keep(@browser.timer(200, () => text("result", "late timer")))
      scope.keep(
        @transport.request("GET", "/pending", "", 5000, 1024, (_, _, _, _) => {
          text("result", "late request")
        }),
      )
    }),
  )
  ignore(
    @browser.by_id("release").listen("click", _ => {
      scope.clear()
      scope.clear()
      @transfer.suspend()
      text("result", "released")
    }),
  )
  ignore(@browser.by_id("rebind").listen("click", _ => mount_transfer()))
  mount_transfer()
  text("result", "ready")
}
