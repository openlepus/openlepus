///|
priv struct History {
  samples : Array[Observation]
  mut hostname : String
  mut uptime : UInt64
  mut interrupted : Bool
}

///|
priv struct Observation {
  at : Int64
  used : UInt64
  gap : Bool
}

///|
priv struct Reading {
  x : Double
  y : Double
  at : Int64
  used : UInt64
}

///|
priv struct Plot {
  line : String
  area : String
  last_y : Double
  ticks : Array[String]
  times : Array[Int64]
  points : Array[Reading]
}

///|
fn History::new() -> History {
  { samples: [], hostname: "", uptime: 0UL, interrupted: false, }
}

///|
fn History::interrupt(self : History) -> Unit {
  self.interrupted = true
}

///|
/// Keep the last real reading per second, including its original outage boundary.
fn History::record(
  self : History,
  now_ms : Int64,
  sample : @model.SystemStatus,
) -> Unit {
  let samples = self.samples
  let mut gap = self.interrupted
  if samples.last() is Some(last) {
    if sample.hostname != self.hostname ||
      sample.uptime_seconds < self.uptime ||
      now_ms < last.at ||
      now_ms - last.at > 900000L {
      samples.clear()
    } else if now_ms / 1000L == last.at / 1000L ||
      (sample.uptime_seconds == self.uptime && now_ms - last.at < 1000L) {
      ignore(samples.pop())
      gap = gap || last.gap
    }
  }
  self.hostname = sample.hostname
  self.uptime = sample.uptime_seconds
  self.interrupted = false
  let used = sample.memory_total_bytes - sample.memory_available_bytes
  samples.push({ at: now_ms, used, gap, })
  while samples[0].at < now_ms - 900000L {
    ignore(samples.remove(0))
  }
}

///|
/// Choose 1, 2 or 5 times a power of ten, in hundredths of the displayed unit.
/// Center a four-step scale on the observed range, leaving room at the edges.
fn history_scale(
  low : UInt64,
  high : UInt64,
) -> (Double, Double, Array[String]) {
  let (unit, label) = if high - low >= 33554432UL || high >= 1099511627776UL {
    (1073741824.0, "GiB")
  } else if high >= 1048576UL {
    (1048576.0, "MiB")
  } else if high >= 1024UL {
    (1024.0, "KiB")
  } else {
    (1.0, "B")
  }
  let needed = (high - low).to_double() / unit * 100.0 / 2.8
  let mut step = if unit == 1.0 { 100.0 } else { 1.0 }
  while step * 10.0 < needed {
    step *= 10.0
  }
  for factor in [1.0, 2.0, 5.0, 10.0] {
    if step * factor >= needed {
      step *= factor
      break
    }
  }
  let center = (low.to_double() + high.to_double()) * 50.0 / unit
  let bottom = ((center / step).round() - 2.0).max(0.0) * step
  let ticks = Array::makei(5, i => {
    let n = (bottom + (4 - i).to_double() * step).to_uint64()
    let whole = n / 100UL
    if n % 100UL == 0UL {
      "\{whole} \{label}"
    } else {
      "\{whole}.\{two(n % 100UL)} \{label}"
    }
  })
  (bottom * unit / 100.0, step * unit / 100.0, ticks)
}

///|
fn History::plot(self : History, window_seconds : Int32) -> Plot? {
  let samples = self.samples
  guard samples.last() is Some(last) && window_seconds > 0 else { return None }
  let start = samples[0].at.max(last.at - window_seconds.to_int64() * 1000L)
  let span = last.at - start
  let times = Array::makei(5, i => start + span * i.to_int64() / 4L)
  let visible = samples.filter(s => s.at >= start)
  let mut low = last.used
  let mut high = last.used
  for s in visible {
    low = low.min(s.used)
    high = high.max(s.used)
  }
  let (bottom, step, ticks) = history_scale(low, high)
  let points : Array[Reading] = []
  let line = StringBuilder()
  let area = StringBuilder()
  let mut left = 0.0
  for i, s in visible {
    let x = if span == 0L {
      1000.0
    } else {
      ((s.at - start).to_double() * 10000.0 / span.to_double()).round() / 10.0
    }
    let height = (s.used.to_double() - bottom) / step * 50.0
    let y = ((200.0 - height).clamp(min=0.0, max=200.0) * 10.0).round() / 10.0
    let segment = if i == 0 || s.gap {
      left = x
      "M\{x} \{y}"
    } else {
      // Horizontal tangents keep the curve between adjacent samples.
      let prev = points[i - 1]
      let mid = ((prev.x + x) * 5.0).round() / 10.0
      "C\{mid} \{prev.y} \{mid} \{y} \{x} \{y}"
    }
    line.write_string(segment)
    area.write_string(segment)
    if i + 1 == visible.length() || visible[i + 1].gap {
      area.write_string("V200H\{left}Z")
    }
    points.push({ x, y, at: s.at, used: s.used, })
  }
  Some({
    line: line.to_string(),
    area: area.to_string(),
    last_y: points[points.length() - 1].y,
    ticks,
    times,
    points,
  })
}
