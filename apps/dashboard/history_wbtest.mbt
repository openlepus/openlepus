///|
test "a reconnect expires a prefix and keeps the exact history boundary" {
  let h = History::new()
  for i in 0..<=600 {
    h.record(i.to_int64() * 1000L, history_sample(i.to_uint64(), 1UL))
  }
  h.interrupt()
  h.record(1499000L, history_sample(1499UL, 2UL))
  assert_eq(h.samples.length(), 3)
  assert_eq(h.samples[0].at, 599000L)
  let full = h.plot(900).unwrap()
  assert_eq(full.points.length(), 3)
  assert_eq(full.line.iter().count_if(c => c == 'M'), 2)
  // The short window starts inside the gap and contains only the new sample.
  let recent = h.plot(60).unwrap()
  assert_eq(recent.times[0], 1439000L)
  assert_eq(recent.points.length(), 1)
  assert_eq(recent.points[0].x, 1000.0)
  assert_eq(h.samples.length(), 3)
}

///|
fn history_sample(seconds : UInt64, used : UInt64) -> @model.SystemStatus {
  {
    hostname: "demo",
    uptime_seconds: seconds,
    memory_total_bytes: 8589934592UL,
    memory_available_bytes: 8589934592UL - used,
  }
}

///|
test "readings in the same second keep only the latest sample" {
  let h = History::new()
  assert_true(h.plot(60) is None)
  h.record(1000L, history_sample(12UL, 200UL))
  h.record(1500L, history_sample(12UL, 201UL))
  let p = h.plot(60).unwrap()
  assert_eq(p.points.length(), 1)
  assert_eq(p.points[0].x, 1000.0)
  assert_eq(p.points[0].at, 1500L)
  assert_eq(p.points[0].used, 201UL)
  assert_eq(p.points[0].y, p.last_y)
  assert_false(p.line.contains("C"))
  assert_true(p.times.all(t => t == 1500L))
}

///|
test "elapsed times place samples, outages split the line and close each area" {
  let h = History::new()
  h.record(1000L, history_sample(1UL, 100UL))
  h.record(2000L, history_sample(2UL, 101UL))
  h.interrupt()
  h.record(8100L, history_sample(8UL, 102UL))
  h.record(8250L, history_sample(8UL, 103UL))
  h.record(9000L, history_sample(9UL, 104UL))
  let p = h.plot(300).unwrap()
  assert_eq(p.times, [1000L, 3000L, 5000L, 7000L, 9000L])
  assert_eq(p.points[0].x, 0.0)
  assert_eq(p.points[1].x, 125.0)
  assert_eq(p.points[3].x, 1000.0)
  assert_eq(p.line.iter().count_if(c => c == 'M'), 2)
  assert_eq(p.line.iter().count_if(c => c == 'C'), 2)
  assert_eq(p.area.iter().count_if(c => c == 'Z'), 2)
  assert_eq(p.ticks, ["106 B", "104 B", "102 B", "100 B", "98 B"])
}

///|
test "only the selected time range determines scale, including small changes" {
  let h = History::new()
  for i in 0..<=1000 {
    let used = if i < 900 { 0UL } else { 4294967296UL + i.to_uint64() * 4096UL }
    h.record(i.to_int64() * 1000L, history_sample(i.to_uint64(), used))
  }
  assert_eq(h.samples[0].at, 100000L)
  for seconds in [60, 300, 900] {
    let p = h.plot(seconds).unwrap()
    assert_eq(p.points.length(), seconds + 1)
    assert_eq(p.times[0], (1000 - seconds).to_int64() * 1000L)
    assert_eq(p.times[4], 1000000L)
    assert_true(p.points.all(r => r.y >= 0.0 && r.y <= 200.0))
    if seconds == 60 {
      assert_true(p.points[0].y - p.last_y > 50.0)
      assert_true(p.ticks.all(t => t.has_suffix(" MiB")))
    }
  }
}

///|
test "reboots, host changes and backwards clocks start a new series" {
  let h = History::new()
  h.record(5000L, history_sample(200UL, 0UL))
  h.record(6000L, history_sample(1UL, 0UL))
  assert_eq(h.samples.length(), 1)
  h.record(2000L, history_sample(2UL, 0UL))
  assert_eq(h.samples.length(), 1)
  h.record(3000L, { ..history_sample(3UL, 0UL), hostname: "other", })
  assert_eq(h.samples.length(), 1)
  assert_true(h.plot(60).unwrap().last_y.is_finite())
}
