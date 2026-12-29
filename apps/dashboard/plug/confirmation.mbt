///|
fn valid_token(key : String) -> Bool {
  key.length() == 32 &&
  key.iter().all(c => c.is_ascii_digit() || (c >= 'a' && c <= 'f'))
}

///|
fn bind_confirmation() -> ((String) -> Unit) -> Unit {
  let mut apply : (String) -> Unit = _ => ()
  let dialog = @browser.by_id("power-confirm")
  let toggle = @browser.by_id("toggle")
  let accept = @browser.by_id("power-accept")
  let cancel = @browser.by_id("power-cancel")
  let mut was_on = false
  let mut intent = 0
  fn forget() {
    intent += 1
    accept.toggle_attr("disabled", false)
    @browser.set_text("access", "")
  }
  fn changed() {
    @browser.disabled("toggle") ||
    was_on != (toggle.attr("aria-checked") == "true")
  }
  fn stale() {
    dialog.dialog(false)
    @browser.set_text(
      "power-note",
      t(
        "State changed. Check before switching.", "状态已变化，请核对后重新操作。",
      ),
    )
  }
  accept.listen("click", _ => {
    guard dialog.has_attr("open") && !accept.has_attr("disabled") else {
      return
    }
    if changed() {
      return stale()
    }
    let attempt = intent
    accept.toggle_attr("disabled", true)
    power_post("/power/confirm", "confirm", (status, key) => {
      guard attempt == intent && dialog.has_attr("open") else { return }
      if changed() {
        return stale()
      }
      if status != 200 || !valid_token(key) {
        @browser.set_text(
          "access",
          t(
            "Check the connection and try again.", "请检查连接后重试。",
          ),
        )
        accept.toggle_attr("disabled", false)
        return
      }
      dialog.dialog(false)
      apply(key)
    })
  })
  |> ignore
  @browser.on_window("pagehide", _ => {
    forget()
    dialog.dialog(false)
  })
  |> ignore
  cancel.listen("click", _ => dialog.dialog(false)) |> ignore
  dialog.listen("close", _ => if !dialog.has_attr("open") { forget() })
  |> ignore
  accept_action => {
    apply = accept_action
    forget()
    was_on = toggle.attr("aria-checked") == "true"
    @browser.set_text(
      "power-title",
      if was_on {
        t("Turn off the outlet?", "关闭插座电源？")
      } else {
        t("Turn on the outlet?", "开启插座电源？")
      },
    )
    @browser.set_text(
      "power-hint",
      t(
        "The change takes effect immediately. This page will not ask again until you reload.",
        "操作将立即生效。刷新页面前，后续开关操作不再询问。",
      ),
    )
    @browser.set_text(
      "power-accept",
      if was_on {
        t("Turn off", "关闭电源")
      } else {
        t("Turn on", "开启电源")
      },
    )
    dialog.dialog(true)
    cancel.focus()
  }
}
