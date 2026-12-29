///|
fn valid_token(key : String) -> Bool {
  key.length() == 32 &&
  key.iter().all(c => c.is_ascii_digit() || (c >= 'a' && c <= 'f'))
}

///|
fn bind_pin() -> ((String) -> Unit) -> Unit {
  let mut apply : (String) -> Unit = _ => ()
  let dialog = @browser.by_id("unlock")
  let toggle = @browser.by_id("toggle")
  let pins = Array::makei(6, i => @browser.by_id("pin").child(i))
  let mut was_on = false
  let mut intent = 0
  fn reset(busy : Bool) {
    for p in pins {
      p.set_value("")
      p.toggle_attr("disabled", busy)
    }
  }
  fn focus(i : Int32) {
    pins[i].focus()
    ignore(@js.any(pins[i])._call("select", []))
  }
  fn forget() {
    intent += 1
    reset(false)
    @browser.set_text("access", "")
  }
  fn verify() {
    let mut code = ""
    for p in pins {
      let s = p.value()
      guard s.length() == 1 && s.iter().all(c => c.is_ascii_digit()) else {
        return
      }
      code += s
    }
    let attempt = intent
    @browser.set_text("access", t("Verifying…", "正在验证…"))
    reset(true)
    power_post("/unlock", code, (status, key) => {
      guard attempt == intent && dialog.has_attr("open") else { return }
      if status != 200 || !valid_token(key) {
        @browser.set_text(
          "access",
          if status == 429 {
            t(
              "Too many attempts. Wait 60 seconds.", "尝试次数过多，请等待 60 秒。",
            )
          } else if status == 0 {
            t("Unable to verify", "无法验证，请检查连接")
          } else {
            t("Incorrect PIN", "PIN 不正确")
          },
        )
        reset(false)
        focus(0)
        return
      }
      dialog.dialog(false)
      if @browser.disabled("toggle") ||
        was_on != (toggle.attr("aria-checked") == "true") {
        @browser.set_text(
          "power-note",
          t(
            "State changed. Check before switching.", "状态已变化，请核对后重新操作。",
          ),
        )
      } else {
        apply(key)
      }
    })
  }
  for i, p in pins {
    p.listen("focus", _ => ignore(@js.any(p)._call("select", []))) |> ignore
    p.listen("input", _ => {
      if !p.value().iter().all(c => c.is_ascii_digit()) {
        p.set_value("")
      }
      if !p.value().is_empty() && i < 5 {
        focus(i + 1)
      }
      verify()
    })
    |> ignore
    p.listen("keydown", e => {
      match e.key() {
        "Backspace" if p.value().is_empty() && i > 0 => {
          e.prevent()
          pins[i - 1].set_value("")
          focus(i - 1)
        }
        "ArrowLeft" if i > 0 => {
          e.prevent()
          focus(i - 1)
        }
        "ArrowRight" if i < 5 => {
          e.prevent()
          focus(i + 1)
        }
        _ => ()
      }
    })
    |> ignore
    p.listen("paste", e => {
      e.prevent()
      let data = @js.any(e)["clipboardData"]
      guard !@js.is_nullish(data) else { return }
      let raw : String = data._call("getData", [@js.any("text")]).cast()
      let text = raw.trim()
      let start = if text.length() == 6 { 0 } else { i }
      guard !text.is_empty() &&
        start + text.length() <= 6 &&
        text.iter().all(c => c.is_ascii_digit()) else {
        return
      }
      for j, c in text {
        pins[start + j].set_value(c.to_string())
      }
      focus((start + text.length()).min(5))
      verify()
    })
    |> ignore
  }
  @browser.on_window("pagehide", _ => {
    forget()
    dialog.dialog(false)
  })
  |> ignore
  @browser.by_id("cancel-pin").listen("click", _ => dialog.dialog(false))
  |> ignore
  dialog.listen("close", _ => if !dialog.has_attr("open") { forget() })
  |> ignore
  @browser.by_id("pin-form").listen("submit", e => e.prevent()) |> ignore
  accept => {
    apply = accept
    forget()
    was_on = toggle.attr("aria-checked") == "true"
    @browser.set_text(
      "pin-hint",
      if was_on {
        t(
          "Enter the 6-digit PIN to turn off immediately.", "输入 6 位 PIN，验证通过后立即关闭电源。",
        )
      } else {
        t(
          "Enter the 6-digit PIN to turn on immediately.", "输入 6 位 PIN，验证通过后立即开启电源。",
        )
      },
    )
    @browser.set_text(
      "pin-title",
      toggle.attr("title") + t(" · Power control", " · 电源控制"),
    )
    dialog.dialog(true)
    focus(0)
  }
}
