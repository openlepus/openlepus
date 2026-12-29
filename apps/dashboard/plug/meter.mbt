///|
priv struct Electrical {
  ms : Double
  values : Array[Double]
}

///|
let readings : Array[Electrical] = []

///|
let metric : Ref[Int32] = Ref(0)

///|
fn reset_chart() -> Unit {
  readings.clear()
  @browser.set_text("range", "—")
  for id in ["meter-line", "meter-fill"] {
    @browser.by_id(id).remove_attr("d")
  }
}

///|
fn update_meter(h : Snapshot) -> Unit {
  guard h.number("fresh") == 1.0 else { return reset_chart() }
  let ms = h.number("ms")
  if readings.last() is Some(last) && (ms <= last.ms || ms - last.ms > 3000.0) {
    reset_chart()
  }
  readings.push({
    ms,
    values: [h.number("mw"), h.number("mv"), h.number("ma")],
  })
  while readings.length() > 61 || ms - readings[0].ms > 60000.0 {
    ignore(readings.remove(0))
  }
  draw_meter()
}

///|
fn draw_meter() -> Unit {
  guard readings.last() is Some(last) else { return }
  let k = metric.val
  let mut lo = last.values[k]
  let mut hi = lo
  for p in readings {
    lo = lo.min(p.values[k])
    hi = hi.max(p.values[k])
  }
  let unit = [" W", " V", " A"][k]
  let digits = if k == 1 { 1 } else { 3 }
  @browser.set_text(
    "range",
    reading(lo, digits) + " – " + reading(hi, digits) + unit,
  )
  let (line, area) = @widgets.trace(
    readings.length(),
    i => (1000.0 - (last.ms - readings[i].ms) / 60.0).round(),
    i => readings[i].values[k] - lo + 1.0,
    hi - lo + 2.0,
  )
  @browser.set_attr("meter-line", "d", line)
  @browser.set_attr("meter-fill", "d", area)
}
