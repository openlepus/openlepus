///|
test "realtime FFI reads the same clock as CLOCK_REALTIME" {
  let before = @linux.Realtime.nanoseconds()
  let actual = @linux.realtime_nanoseconds()
  let after = @linux.Realtime.nanoseconds()
  assert_true(before <= actual && actual <= after)
}
