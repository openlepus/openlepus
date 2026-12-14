///|
fn enable(id : String) -> Unit = "browser" "enable"

///|
fn on_click(id : String, action : FuncRef[() -> Unit]) -> Unit = "browser" "onClick"

///|
fn load_setting(key : String) -> String = "browser" "load"

///|
fn save_setting(key : String, value : String) -> Unit = "browser" "save"

///|
fn copy_text(id : String, result : FuncRef[(Bool) -> Unit]) -> Unit = "browser" "copy"

///|
let dark_mode : Ref[Bool] = { val: false, }

///|
fn theme(dark : Bool) -> String {
  dark_mode.val = dark
  let mode = if dark { "dark" } else { "light" }
  attr("page", "data-theme", mode)
  attr("theme", "aria-pressed", dark.to_string())
  attr(
    "theme-icon",
    "href",
    if dark {
      "/icons.svg#sun"
    } else {
      "/icons.svg#contrast"
    },
  )
  mode
}

///|
fn bind_controls() -> Unit {
  ignore(theme(load_setting("theme") == "dark"))
  on_click("theme", () => save_setting("theme", theme(!dark_mode.val)))
  on_click("copy", () => {
    copy_text("hostname", ok => {
      text("notice", if ok { tr("copied") } else { tr("copy_failed") })
      schedule("notice", 0, 2000, _ => text("notice", ""))
    })
  })
}

///|
fn plot_key(key : String) -> Bool {
  match key {
    "Escape" => chart.inspect_at(-1.0)
    "ArrowLeft" | "ArrowDown" => chart.step(-1)
    "ArrowRight" | "ArrowUp" => chart.step(1)
    "Home" => chart.step(-1000)
    "End" => chart.step(1000)
    _ => return false
  }
  true
}
