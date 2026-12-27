///|
fn text(id : String, value : String) -> Unit = "transfer" "text"

///|
fn mount_transfer() -> Unit {
  @transfer.bind("/upload", on_busy=busy => text("busy", busy.to_string()))
}

///|
fn main {
  let scope = @browser.Scope::new()
  scope.keep(
    @browser.on("name", "input", false, () => {
      text("result", @browser.value("name"))
    }),
  )
  scope.keep(
    @browser.on("checkbox", "change", false, () => {
      text("result", @browser.checked("checkbox").to_string())
    }),
  )
  scope.keep(
    @browser.on_form("name", () => {
      text("result", "submitted " + @browser.value("name"))
    }),
  )
  ignore(
    @browser.on("arm", "click", false, () => {
      scope.keep(@browser.timer(200, () => text("result", "late timer")))
      scope.keep(
        @transport.request("GET", "/pending", "", 5000, 1024, (_, _, _, _) => {
          text("result", "late request")
        }),
      )
    }),
  )
  ignore(
    @browser.on("release", "click", false, () => {
      scope.clear()
      scope.clear()
      @transfer.suspend()
      text("result", "released")
    }),
  )
  ignore(@browser.on("rebind", "click", false, mount_transfer))
  mount_transfer()
  text("result", "ready")
}
