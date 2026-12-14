///|
test "the default and selectable history windows fit fifteen minutes" {
  assert_eq(@model.trend_windows_seconds(), [60, 300, 900])
}
