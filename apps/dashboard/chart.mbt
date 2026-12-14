///|
fn percent_style(id : String, property : String, value : Double) -> Unit = "browser" "percentStyle"

///|
fn clock_ms() -> Double = "browser" "clockMs"

///|
fn local_time(ms : Double) -> String = "browser" "localTime"

///|
fn bind_plot(
  range : FuncRef[(Int32) -> Unit],
  inspect_at : FuncRef[(Double) -> Unit],
  key : FuncRef[(String) -> Bool],
) -> Unit = "browser" "bindPlot"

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
  window: @model.trend_windows_seconds()[0],
  points: [],
  cursor: None,
}

///|
fn Chart::render(self : Chart) -> Unit {
  guard self.history.plot(self.window) is Some(plot) else { return }
  self.points = plot.points
  let count = plot.points.length()
  attr("chart", "data-points", count.to_string())
  attr("line", "d", plot.line)
  attr("area", "d", plot.area)
  percent_style("latest", "top", plot.last_y / 2.0)
  attr("plot", "aria-valuemax", (count - 1).to_string())
  let seconds = (plot.times[4] - plot.times[0]) / 1000L
  for i in 0..<5 {
    text("tick\{i}", plot.ticks[i])
    let show = i == 4 || (i == 0 && count > 1) || seconds >= 4L
    text(
      "at\{i}",
      if show {
        local_time(plot.times[i].to_double())
      } else {
        ""
      },
    )
  }
  text(
    "span",
    if seconds < 60L {
      tr("record_seconds", params={ "seconds": seconds.to_string() })
    } else {
      tr("record_minutes", params={
        "minutes": (seconds / 60L).to_string(),
        "seconds": (seconds % 60L).to_string(),
      })
    },
  )
  if count == 1 {
    text("empty", tr("next"))
  }
  self.inspect_at(self.cursor.unwrap_or(-1.0))
}

///|
fn Chart::select(self : Chart, window : Int32) -> Unit {
  let windows = @model.trend_windows_seconds()
  guard windows.contains(window) else { return }
  self.window = window
  self.cursor = None
  for size in windows {
    attr("range\{size}", "aria-pressed", (size == window).to_string())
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
  attr("plot", "aria-valuenow", index.to_string())
  attr(
    "plot",
    "aria-valuetext",
    tr("sample", params={ "time": time, "value": value }),
  )
  attr("cursor", "data-show", (x >= 0.0).to_string())
  if x < 0.0 {
    self.cursor = None
    return
  }
  self.cursor = Some(x)
  percent_style("cursor", "left", point.x / 10.0)
  percent_style("cursor", "--y", point.y / 2.0)
  attr("cursor", "data-side", if point.x > 500.0 { "left" } else { "right" })
  text("sample-time", time)
  text("sample-value", value)
}

///|
fn Chart::step(self : Chart, delta : Int32) -> Unit {
  guard !self.points.is_empty() else { return }
  let index = self.nearest(self.cursor.unwrap_or(1000.0))
  let next = (index + delta).clamp(min=0, max=self.points.length() - 1)
  self.inspect_at(self.points[next].x)
}
