///|
fn load_setting(key : String) -> String {
  @browser.load_local(key, "")
}

///|
fn save_setting(key : String, value : String) -> Unit {
  ignore(@browser.save_local(key, value))
}

///|
fn system_theme(changed : (Bool) -> Unit) -> Unit {
  let query = "(prefers-color-scheme: dark)"
  changed(@browser.matches_media(query))
  listeners.keep(@browser.on_media(query, changed))
}

///|
let follow_system : Ref[Bool] = Ref(true)

///|
let dark_mode : Ref[Bool] = { val: false, }

///|
fn theme(dark : Bool) -> String {
  dark_mode.val = dark
  let mode = if dark { "dark" } else { "light" }
  attr(Page, "data-theme", mode)
  attr(Theme, "aria-pressed", dark.to_string())
  attr(
    ThemeIcon,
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
  let stored = load_setting("theme")
  if stored == "dark" || stored == "light" {
    ignore(theme(stored == "dark"))
  } else {
    system_theme(dark => if follow_system.val { ignore(theme(dark)) })
  }
  on_click(Theme, () => {
    follow_system.val = false
    save_setting("theme", theme(!dark_mode.val))
  })
}

///|
fn bind_copy() -> Unit {
  on_click(Copy, () => {
    copy_text(Hostname, ok => {
      localized(Notice, () => if ok { tr(Copied) } else { tr(CopyFailed) })
      schedule("notice", 0, 2000, _ => text(Notice, ""))
    })
  })
}

///|
fn plot_key(key : String) -> Bool {
  match key {
    "Escape" => chart.inspect_at(-1.0)
    "ArrowLeft" | "ArrowDown" => chart.step(-1)
    "ArrowRight" | "ArrowUp" => chart.step(1)
    "Home" => chart.inspect_at(0.0)
    "End" => chart.inspect_at(@ui.PLOT_WIDTH.to_double())
    _ => return false
  }
  true
}
