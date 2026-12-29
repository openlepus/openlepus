///|
priv struct Point {
  ms : Double
  down : Double
  up : Double
  time : String
}

///|
let history : Array[Point] = []

///|
let previous : Ref[Snapshot?] = Ref(None)

///|
let paused : Ref[Bool] = Ref(false)

///|
fn reset() -> Unit {
  previous.val = None
  history.clear()
  for key in ["download", "upload"] {
    @browser.set_text(key + "-rate", "—")
    @browser.set_text(key + "-unit", "")
    for part in ["-area", "-line"] {
      @browser.by_id(key + part).remove_attr("d")
    }
  }
  @browser.set_attr("traffic-plot", "data-points", "0")
  @browser.set_text("traffic-empty", t("Waiting for samples", "等待采样"))
  @browser.set_text("traffic-scale", "")
  @browser.set_text("traffic-when", "")
}

///|
fn draw(i : Int32) -> Unit {
  guard history.get(i) is Some(p) else { return }
  @browser.set_attr("traffic-plot", "aria-valuenow", i.to_string())
  @browser.set_attr(
    "traffic-plot",
    "aria-valuemax",
    (history.length() - 1).to_string(),
  )
  @browser.set_attr(
    "traffic-plot",
    "aria-valuetext",
    decimal(p.down) + " / " + decimal(p.up) + " kbps",
  )
  @browser.set_text("traffic-when", p.time)
  @browser.set_text("download-rate", decimal(p.down))
  @browser.set_text("upload-rate", decimal(p.up))
  @browser.set_text("download-unit", "kbps")
  @browser.set_text("upload-unit", "kbps")
}

///|
extern "js" fn bind_input(
  toggle : () -> Unit,
  inspect : (Int32) -> Unit,
) -> Unit =
  #|(toggle,inspect) => {
  #| const plot=document.getElementById('traffic-plot')
  #| const pause=document.getElementById('traffic-pause')
  #| pause.disabled=false
  #| pause.onclick=toggle
  #| plot.onkeydown=e=>{
  #|   const i=+plot.getAttribute('aria-valuenow')
  #|   const target={Home:0,End:+plot.dataset.points-1,ArrowLeft:i-1,ArrowRight:i+1}[e.key]
  #|   if(target!==undefined){e.preventDefault(); inspect(target)}
  #| }
  #| plot.onclick = e=>inspect(Math.round((e.clientX-plot.getBoundingClientRect().left)/plot.clientWidth*(plot.dataset.points-1)))
  #| plot.onpointermove = e=>{if(pause.dataset.state==='held')plot.onclick(e)}
  #|}

///|
fn bind_plot() -> Unit {
  fn toggle() {
    paused.val = !paused.val
    @browser.set_attr(
      "traffic-pause",
      "data-state",
      if paused.val {
        "held"
      } else {
        "live"
      },
    )
    if !paused.val {
      reset()
    }
  }
  bind_input(toggle, i => {
    if !paused.val {
      toggle()
    }
    draw(i)
  })
}

///|
fn sample(h : Snapshot, link : Int32) -> Unit {
  guard !paused.val else { return }
  let ms = h.number("ms")
  guard previous.val is Some(prev) else {
    reset()
    previous.val = Some(h)
    return
  }
  let elapsed = ms - prev.number("ms")
  fn delta(key : String) {
    h.counter(key, link) - prev.counter(key, link)
  }
  let rx = delta("rx")
  let tx = delta("tx")
  guard elapsed > 0.0 && elapsed <= 5000.0 && rx >= 0.0 && tx >= 0.0 else {
    return reset()
  }
  previous.val = Some(h)
  history.push({
    ms,
    down: rx * 8.0 / elapsed,
    up: tx * 8.0 / elapsed,
    time: local_time(),
  })
  while history.length() > 61 || ms - history[0].ms > 60000.0 {
    ignore(history.remove(0))
  }
  let mut max = 1.0
  for p in history {
    max = max.max(p.up).max(p.down)
  }
  max = max.to_int().to_double() + 1.0
  @browser.set_text("traffic-scale", max.to_int().to_string() + " kbps")
  let span = ms - history[0].ms
  @browser.set_text(
    "traffic-span",
    ((span + 500.0) / 1000.0).to_int().to_string() + " s",
  )
  @browser.set_text("traffic-empty", "")
  @browser.set_attr("traffic-plot", "data-points", history.length().to_string())
  for key in ["download", "upload"] {
    let path = StringBuilder()
    for j, p in history {
      let rate = if key == "download" { p.down } else { p.up }
      path.write_string(if j == 0 { "M" } else { "L" })
      path.write_string(
        decimal(1000.0 * (p.ms - history[0].ms) / span.max(1.0)) +
        " " +
        decimal(200.0 - 200.0 * rate / max),
      )
    }
    @browser.set_attr(key + "-line", "d", path.to_string())
    @browser.set_attr(key + "-area", "d", path.to_string() + " L1000 200 H0 Z")
  }
  draw(history.length() - 1)
}
