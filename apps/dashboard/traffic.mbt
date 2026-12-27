///|
fn bind_inspector(
  id : String,
  select : (Double) -> Unit,
  key : (String) -> Bool,
) -> Unit {
  listeners.on_plot(id, select, key, hover=false)
}

///|
priv struct TrafficChart {
  history : TrafficHistory
  mut measured : Bool
  mut held : Array[TrafficPoint]?
  mut index : Int32
}

///|
let traffic : TrafficChart = {
  history: TrafficHistory::new(),
  measured: false,
  held: None,
  index: 0,
}

///|
fn bind_traffic() -> Unit {
  ignore(
    readings.network(net => net.traffic, value => {
      traffic.measured = value is Some(_)
      if value is Some(rate) {
        traffic.history.record(rate, clock_ms())
      } else {
        traffic.history.interrupted = true
      }
      if traffic.held is None {
        traffic.render()
      }
    }),
  )
  on_click(TrafficPause, () => {
    if traffic.held is Some(_) {
      traffic.follow()
    } else {
      traffic.hold(traffic.history.points.length() - 1)
    }
  })
  bind_inspector(
    @ui.Element::TrafficPlot.id(),
    fraction => {
      let points = traffic.held.unwrap_or(traffic.history.points)
      guard !points.is_empty() else { return }
      let x = fraction * @ui.PLOT_WIDTH.to_double()
      let mut index = 0
      for i in 1..<points.length() {
        if (traffic_x(points, i - 1) + traffic_x(points, i)) / 2.0 > x {
          break
        }
        index = i
      }
      traffic.hold(index)
    },
    key => {
      let last = traffic.held.unwrap_or(traffic.history.points).length() - 1
      guard last >= 0 else { return false }
      let index = if traffic.held is None { last } else { traffic.index }
      match key {
        "Escape" => traffic.follow()
        "ArrowLeft" | "ArrowDown" => traffic.hold(index - 1)
        "ArrowRight" | "ArrowUp" => traffic.hold(index + 1)
        "Home" => traffic.hold(0)
        "End" => traffic.hold(last)
        _ => return false
      }
      true
    },
  )
}

///|
fn TrafficChart::hold(self : TrafficChart, index : Int32) -> Unit {
  if self.held is None {
    guard !self.history.points.is_empty() else { return }
    self.held = Some(self.history.points.copy())
    attr(TrafficPause, "data-state", "held")
  }
  let points = self.held.unwrap()
  self.index = index.clamp(min=0, max=points.length() - 1)
  self.readout(points, self.index)
}

///|
fn TrafficChart::follow(self : TrafficChart) -> Unit {
  self.held = None
  attr(TrafficPause, "data-state", "live")
  self.render()
  if readings.sample.get() is None {
    text(TrafficWhen, tr(LastKnown))
  }
}

///|
fn TrafficChart::render(self : TrafficChart) -> Unit {
  let points = self.history.points
  let count = points.length()
  attr(TrafficPlot, "data-points", count.to_string())
  disabled(TrafficPause, count == 0)
  if count == 0 || !self.measured {
    for direction in [@ui.Download, Upload] {
      text(Rate(direction), "—")
      text(RateUnit(direction), "")
    }
    text(TrafficWhen, "")
    attr(TrafficPlot, "aria-valuetext", tr(NoRate))
    text(TrafficEmpty, tr(NoRate))
    return
  }
  let scale = traffic_scale(points)
  for direction in [@ui.Download, Upload] {
    let (line, shade) = traffic_path(points, direction, scale)
    attr(Trace(direction), "d", line)
    attr(Shade(direction), "d", shade)
  }
  let (amount, unit) = bitrate(scale)
  text(TrafficScale, "\{amount} \{unit}")
  let seconds = (points[count - 1].rate.at_ms - points[0].rate.at_ms) / 1000UL
  localized(TrafficSpan, () => {
    if seconds > 0UL {
      tr(RateSpan(seconds=seconds.to_string()))
    } else {
      ""
    }
  })
  localized(TrafficEmpty, () => if count == 1 { tr(NoRate) } else { "" })
  attr(TrafficPlot, "aria-valuemax", (count - 1).to_string())
  self.readout(points, count - 1)
}

///|
fn TrafficChart::readout(
  self : TrafficChart,
  points : Array[TrafficPoint],
  index : Int32,
) -> Unit {
  let point = points[index]
  let time = local_time(point.received)
  let labels = [time]
  for direction in [@ui.Download, Upload] {
    let (amount, unit) = bitrate(direction.rate(point.rate))
    text(Rate(direction), amount)
    text(RateUnit(direction), unit)
    labels.push("\{tr(RateLabel(direction))} \{amount} \{unit}")
  }
  attr(TrafficPlot, "aria-valuenow", index.to_string())
  attr(TrafficPlot, "aria-valuetext", labels.join(" · "))
  if self.held is Some(_) {
    coordinate(
      TrafficCursor,
      "data-x",
      traffic_x(points, index) * 100.0 / @ui.PLOT_WIDTH.to_double(),
    )
    text(TrafficWhen, tr(Paused) + " · " + time)
  } else {
    text(TrafficWhen, tr(Current))
  }
}
