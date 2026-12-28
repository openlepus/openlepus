///|
fn bind_language(changed : () -> Unit) -> Unit {
  listeners.on_click("language", changed, preserve_focus=true)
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
let controls : @browser.Mount[@ui.Element, @ui.Message] = listeners.mount(
  identify=@ui.Element::id,
  text=tr,
)

///|
let labels : @browser.Labels = controls.labels

///|
fn localized(id : @ui.Element, render : () -> String) -> Unit {
  labels.localized(id.id(), render)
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
  labels.refresh()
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
  if last_leases.val is Some(view) {
    draw_leases(view)
  }
  render_operations()
  if activity.open {
    render_history(false, translate=true)
  }
  translate_table()
}
