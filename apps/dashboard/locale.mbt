///|
fn bind_language(changed : () -> Unit) -> Unit {
  let node = @browser.by_id("language")
  listeners.keep(node.listen("mousedown", event => event.prevent()))
  listeners.keep(node.listen("click", _ => changed()))
}

///|
fn swap_language(next : String) -> Bool {
  guard @browser.swap_language(next, "ltr") else { return false }
  @browser.cookie(
    "openlepus_lang=" + next + "; Path=/; Max-Age=31536000; SameSite=Strict",
  )
  true
}

///|
/// One presentation per field. A plain text write forgets the prior label.
/// Retain only formatting inputs, never a device command or an input setter.
let translations : Map[String, () -> String] = Map([])

///|
fn localized(id : @ui.Element, render : () -> String) -> Unit {
  let key = id.id()
  translations[key] = render
  dom_text(key, render())
}

///|
fn set_label(id : @ui.Element, key : @ui.Message) -> Unit {
  localized(id, () => tr(key))
}

///|
fn change_language() -> Unit {
  guard swap_language(if language() == "en" { "zh-CN" } else { "en" }) else {
    return
  }
  locale.set(@ui.negotiate(language()))
  for id, render in translations {
    dom_text(id, render())
  }
  if has(Resources) {
    chart.render()
  }
  if has(TrafficPlot) {
    if traffic.held is Some(points) {
      traffic.readout(points, traffic.index)
    } else {
      traffic.render()
      if readings.sample.get() is None {
        text(TrafficWhen, tr(LastKnown))
      }
    }
  }
  for i in 0..<editor_rows.length() {
    reservation_labels(i)
  }
  if last_leases.val is Some(view) {
    draw_leases(view)
  }
  render_operations()
  if activity.open {
    render_history(false, translate=true)
  }
  translate_table()
}
