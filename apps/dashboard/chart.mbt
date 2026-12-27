///|
fn clock_ms() -> Double {
  @browser.now()
}

///|
fn local_time(ms : Double) -> String {
  @browser.format_time(ms)
}

///|
fn bind_plot(
  id : String,
  range : (Int32) -> Unit,
  inspect_at : (Double) -> Unit,
  key : (String) -> Bool,
) -> Unit {
  @browser.each("[data-range]", node => {
    let n = @string.parse_int(node.attr("data-range")) catch { _ => -1 }
    listeners.keep(node.listen("click", _ => range(n)))
  })
  plot_events(id, inspect_at, key, true)
}

///|
priv struct Chart {
  history : History
  mut window : Int32
  mut points : Array[Reading]
  mut cursor : Double?
}

///|
let chart : Chart = {
  history: History::new(),
  window: @ui.trend_windows_seconds()[0],
  points: [],
  cursor: None,
}

///|
fn Chart::render(self : Chart) -> Unit {
  guard self.history.plot(self.window) is Some(plot) else { return }
  self.points = plot.points
  let count = plot.points.length()
  attr(Chart, "data-points", count.to_string())
  attr(Line, "d", plot.line)
  attr(Area, "d", plot.area)
  coordinate(
    Latest,
    "data-y",
    plot.last_y * 100.0 / @ui.PLOT_HEIGHT.to_double(),
  )
  attr(Plot, "aria-valuemax", (count - 1).to_string())
  let last = @ui.PLOT_INTERVALS
  let seconds = (plot.times[last] - plot.times[0]) / 1000L
  for i in 0..<@ui.PLOT_TICKS {
    text(Tick(i), plot.ticks[i])
    let show = i == last || (i == 0 && count > 1) || seconds >= last.to_int64()
    text(At(i), if show { local_time(plot.times[i].to_double()) } else { "" })
  }
  text(
    Span,
    if seconds < 60L {
      tr(RecordSeconds(seconds=seconds.to_string()))
    } else {
      tr(
        RecordMinutes(
          minutes=(seconds / 60L).to_string(),
          seconds=(seconds % 60L).to_string(),
        ),
      )
    },
  )
  if count == 1 {
    text(Empty, tr(Next))
  }
  self.inspect_at(self.cursor.unwrap_or(-1.0))
}

///|
fn Chart::select(self : Chart, window : Int32) -> Unit {
  let windows = @ui.trend_windows_seconds()
  guard windows.contains(window) else { return }
  self.window = window
  self.cursor = None
  for size in windows {
    attr(Range(size), "aria-pressed", (size == window).to_string())
  }
  self.render()
}

///|
fn Chart::nearest(self : Chart, x : Double) -> Int32 {
  let points = self.points
  for i in 1..<points.length() {
    if x < (points[i - 1].x + points[i].x) / 2.0 {
      return i - 1
    }
  }
  points.length() - 1
}

///|
fn Chart::inspect_at(self : Chart, x : Double) -> Unit {
  guard !self.points.is_empty() else { return }
  let index = if x < 0.0 { self.points.length() - 1 } else { self.nearest(x) }
  let point = self.points[index]
  let time = local_time(point.at.to_double())
  let value = memory(point.used)
  attr(Plot, "aria-valuenow", index.to_string())
  attr(Plot, "aria-valuetext", tr(Sample(time~, value~)))
  attr(Cursor, "data-show", (x >= 0.0).to_string())
  if x < 0.0 {
    self.cursor = None
    return
  }
  self.cursor = Some(x)
  let x_percent = point.x * 100.0 / @ui.PLOT_WIDTH.to_double()
  coordinate(Cursor, "data-x", x_percent)
  coordinate(Cursor, "data-y", point.y * 100.0 / @ui.PLOT_HEIGHT.to_double())
  attr(Cursor, "data-side", if x_percent > 50.0 { "left" } else { "right" })
  text(SampleTime, time)
  text(SampleValue, value)
}

///|
fn Chart::step(self : Chart, delta : Int32) -> Unit {
  guard !self.points.is_empty() else { return }
  let index = self.nearest(self.cursor.unwrap_or(@ui.PLOT_WIDTH.to_double()))
  let next = (index + delta).clamp(min=0, max=self.points.length() - 1)
  self.inspect_at(self.points[next].x)
}
