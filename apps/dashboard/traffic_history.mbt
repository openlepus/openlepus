///|
/// Keep the newest observation per device second. A held view owns at most
/// one more window, even if a user leaves it open for hours.
priv struct TrafficPoint {
  rate : @model.WanRate
  received : Double
  gap : Bool
}

///|
priv struct TrafficHistory {
  points : Array[TrafficPoint]
  mut interrupted : Bool
}

///|
fn TrafficHistory::new() -> TrafficHistory {
  { points: [], interrupted: false, }
}

///|
fn TrafficHistory::record(
  self : TrafficHistory,
  rate : @model.WanRate,
  received : Double,
) -> Unit {
  let points = self.points
  let window = @ui.TRAFFIC_SECONDS.to_uint64() * 1000UL
  let mut gap = self.interrupted
  if points.last() is Some(last) {
    // A snapshot may replay the last sample. Keep its original receipt
    // time and any pending gap for the next distinct observation.
    if rate == last.rate {
      return
    }
    let at = last.rate.at_ms
    if rate.at_ms < at || rate.at_ms - at > window {
      points.clear()
    } else {
      // A dropped observation has the same visual boundary as a reconnect.
      if at != rate.at_ms {
        gap = gap || rate.at_ms - at != rate.interval_ms
      }
      if rate.at_ms / 1000UL == at / 1000UL {
        ignore(points.pop())
        gap = gap || last.gap
      }
    }
  }
  self.interrupted = false
  points.push({ rate, received, gap, })
  if rate.at_ms - points[0].rate.at_ms > window {
    points.retain(point => rate.at_ms - point.rate.at_ms <= window)
  }
}

///|
/// A common zero-based scale lets the two directions be compared directly.
fn traffic_scale(points : Array[TrafficPoint]) -> Double {
  let peak = points.fold(init=1.0, (peak, p) => {
    peak.max(p.rate.download_bps).max(p.rate.upload_bps)
  })
  let mut unit = 1.0
  while unit * 10.0 < peak {
    unit *= 10.0
  }
  (peak / unit).ceil() * unit
}

///|
fn traffic_x(points : Array[TrafficPoint], index : Int32) -> Double {
  let start = points[0].rate.at_ms
  let span = points[points.length() - 1].rate.at_ms - start
  if span == 0UL {
    return @ui.PLOT_WIDTH.to_double()
  }
  let elapsed = points[index].rate.at_ms - start
  (elapsed.to_double() * @ui.PLOT_WIDTH.to_double() / span.to_double()).round()
}

///|
/// Close each fill independently. No stroke or shaded area spans a gap.
fn traffic_path(
  points : Array[TrafficPoint],
  direction : @ui.Direction,
  scale : Double,
) -> (String, String) {
  let line = StringBuilder()
  let area = StringBuilder()
  let mut left = 0.0
  let height = @ui.PLOT_HEIGHT.to_double()
  for i, point in points {
    let x = traffic_x(points, i)
    let y = (height * (1.0 - direction.rate(point.rate) / scale)).round()
    let step = if i == 0 || point.gap {
      left = x
      // A zero-length segment with round caps marks an isolated sample.
      "M\{x} \{y}h0"
    } else {
      "L\{x} \{y}"
    }
    line.write_string(step)
    area.write_string(step)
    if i + 1 == points.length() || points[i + 1].gap {
      area.write_string("V\{@ui.PLOT_HEIGHT}H\{left}Z")
    }
  }
  (line.to_string(), area.to_string())
}
