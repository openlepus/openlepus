///|
test "E2E diagnostics retain only recent fixed markers even on lines with credentials" {
  let trace : BootTrace = { start: 7L, lines: 0, last_ms: 0, events: [], }
  for i in 0..<30 {
    trace.observe("lease=private address", 7L + i.to_int64())
  }
  trace.observe("routing ready token=secret", 38L)
  trace.observe("private key", 39L)
  assert_eq(trace.lines, 32)
  assert_eq(trace.last_ms, 32L)
  assert_eq(trace.events.length(), 24)
  assert_eq(trace.events[0], "7ms lease=")
  assert_eq(trace.events.last(), Some("31ms routing ready"))
  assert_false(trace.events.join(" ").contains("private"))
}
