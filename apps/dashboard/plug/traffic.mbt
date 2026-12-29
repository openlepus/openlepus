///|
priv struct Point {
  ms : Double
  down : Double
  up : Double
  rx : Double
  tx : Double
  time : String
}

///|
let history : Array[Point] = []

///|
let previous : Ref[Snapshot?] = Ref(None)

///|
let paused : Ref[Bool] = Ref(false)

///|
let selected_sample : Ref[Int32] = Ref(0)

///|
extern "js" fn hundredths(n : Double) -> String =
  #|n => n.toFixed(2)

///|
fn rate(kbps : Double) -> (String, String) {
  if kbps >= 1000.0 {
    (hundredths(kbps / 1000.0), "Mbps")
  } else {
    (decimal(kbps), "kbps")
  }
}

///|
fn amount(bytes : Double) -> String {
  if bytes >= 1048576.0 {
    hundredths(bytes / 1048576.0) + " MiB"
  } else {
    kib(bytes)
  }
}

///|
fn reset() -> Unit {
  previous.val = None
  history.clear()
  for key in ["download", "upload"] {
    @browser.set_text(key + "-rate", "—")
    @browser.set_text(key + "-unit", "")
    @browser.set_text(key + "-volume", "")
    for part in ["-area", "-line"] {
      @browser.by_id(key + part).remove_attr("d")
    }
  }
  @browser.set_attr("traffic-plot", "data-points", "0")
  @browser.set_text("traffic-empty", t("Waiting for samples", "等待采样"))
  @browser.set_text("traffic-scale", "")
  @browser.set_text("traffic-when", "")
  @browser.set_text("traffic-span", "")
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
  selected_sample.val = i
  let first = history[0]
  let last = history[history.length() - 1]
  let span = last.ms - first.ms
  @browser.set_attr(
    "traffic-cursor",
    "style",
    "left:" + decimal(100.0 * (p.ms - first.ms) / span.max(1.0)) + "%",
  )
  @browser.set_text(
    "traffic-when",
    (if paused.val {
      t("Paused · ", "已暂停 · ")
    } else {
      t("Live · ", "实时 · ")
    }) +
    p.time,
  )
  let window = ((span + 500.0) / 1000.0).to_int().to_string() + t(" s", " 秒")
  @browser.set_text("traffic-span", t("Last ", "最近 ") + window)
  for
    (key, value, bytes) in [
      ("download", p.down, last.rx - first.rx),
      ("upload", p.up, last.tx - first.tx),
    ] {
    let (reading, unit) = rate(value)
    @browser.set_text(key + "-rate", reading)
    @browser.set_text(key + "-unit", unit)
    @browser.set_text(
      key + "-volume",
      if span > 0.0 {
        window + " · " + amount(bytes)
      } else {
        "—"
      },
    )
  }
  let (scale, unit) = rate(ceiling.val)
  @browser.set_text(
    "traffic-scale",
    t("Axis max ", "纵轴上限 ") + scale + " " + unit,
  )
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
    if paused.val {
      draw(history.length() - 1)
    } else {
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
let ceiling : Ref[Double] = Ref(1.0)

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
    rx: h.counter("rx", link),
    tx: h.counter("tx", link),
    down: rx * 8.0 / elapsed,
    up: tx * 8.0 / elapsed,
    time: local_time(),
  })
  while history.length() > 31 || ms - history[0].ms > 30000.0 {
    ignore(history.remove(0))
  }
  let mut max = 1.0
  for p in history {
    max = max.max(p.up).max(p.down)
  }
  let step = if max >= 1000.0 {
    500.0
  } else if max >= 100.0 {
    50.0
  } else {
    10.0
  }
  max = ((max / step).to_int() + 1).to_double() * step
  ceiling.val = max
  let span = ms - history[0].ms
  @browser.set_text("traffic-empty", "")
  @browser.set_attr("traffic-plot", "data-points", history.length().to_string())
  for key in ["download", "upload"] {
    let (line, area) = @widgets.trace(
      history.length(),
      i => (1000.0 * (history[i].ms - history[0].ms) / span.max(1.0)).round(),
      i => if key == "download" { history[i].down } else { history[i].up },
      max,
    )
    @browser.set_attr(key + "-line", "d", line)
    @browser.set_attr(key + "-area", "d", area)
  }
  draw(history.length() - 1)
}
