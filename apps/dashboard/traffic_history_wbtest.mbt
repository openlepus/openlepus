///|
fn traffic_sample(
  at_ms : UInt64,
  interval_ms~ : UInt64 = 1000UL,
) -> @model.WanRate {
  { at_ms, interval_ms, download_bps: 100.0, upload_bps: 154.0, }
}

///|
test "the traffic window keeps both endpoints and one reading per device second" {
  let h = TrafficHistory::new()
  for i in 1..<(@ui.TRAFFIC_SECONDS + 3) {
    h.record(traffic_sample(i.to_uint64() * 1000UL), i.to_double())
  }
  assert_eq(h.points.length(), @ui.TRAFFIC_SECONDS + 1)
  assert_eq(h.points[0].rate.at_ms, 2000UL)
  assert_eq(traffic_scale(h.points), 200.0)
  let end = h.points.last().unwrap().rate.at_ms
  h.record(traffic_sample(end + 500UL, interval_ms=500UL), 1.0)
  assert_eq(h.points.length(), @ui.TRAFFIC_SECONDS)
  assert_eq(h.points[0].rate.at_ms, 3000UL)
  assert_false(h.points.last().unwrap().gap)
  h.record(traffic_sample(1000UL), 2.0)
  assert_eq(h.points.length(), 1)
  assert_eq(traffic_x(h.points, 0), @ui.PLOT_WIDTH.to_double())
  h.record(traffic_sample(end), 3.0)
  assert_eq(h.points.length(), 1)
}

///|
test "replayed snapshots keep the original time and gaps split both strokes and fills" {
  let h = TrafficHistory::new()
  h.record(traffic_sample(1000UL), 1.0)
  h.record(traffic_sample(2000UL), 2.0)
  h.interrupted = true
  h.record(traffic_sample(2000UL), 3.0)
  assert_eq(h.points.last().unwrap().received, 2.0)
  h.record(traffic_sample(3000UL), 4.0)
  h.record(traffic_sample(3400UL, interval_ms=400UL), 5.0)
  h.record(traffic_sample(5000UL), 6.0)
  assert_eq(h.points.length(), 4)
  assert_eq(traffic_x(h.points, 1), 250.0)
  for direction in [@ui.Upload, Download] {
    let (line, area) = traffic_path(
      h.points,
      direction,
      traffic_scale(h.points),
    )
    assert_eq(line.iter().count_if(c => c == 'M'), 3)
    assert_eq(line.iter().count_if(c => c == 'L'), 1)
    assert_eq(area.iter().count_if(c => c == 'Z'), 3)
  }
}
