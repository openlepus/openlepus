///|
test "DHCP distinguishes unknown, collapsed, failed and empty results" {
  fn summary(state : LeaseTable, capacity : Int32?) {
    state.summary(capacity, "empty", "failed")
  }
  let row = _ => ("client", "192.0.2.100", "mac", "time")
  assert_eq(summary(Unavailable(None), None), ("—", "failed", 0))
  assert_eq(summary(Unavailable(Some(2)), Some(4)), ("2 / 4", "failed", 0))
  assert_eq(summary(SummaryOnly(2), Some(4)), ("2 / 4", "—", 0))
  assert_eq(summary(Loaded(0, row), None), ("0", "empty", 0))
  assert_eq(summary(Loaded(4, row), Some(4)), ("4 / 4", "", 4))
}

///|
test "an absent DNS reading differs from an unsupported counter" {
  assert_eq(DnsCounter::NotReported.text(format=x => x, missing="—"), "—")
  assert_eq(DnsCounter::Hidden.text(format=x => x, missing="—"), "")
}

///|
test "DNS counters preserve zero and decimal precision before formatting" {
  for value in ["0", "18446744073709551615"] {
    assert_eq(
      DnsCounter::Count(value).text(format=x => "[" + x + "]", missing="—"),
      "[" + value + "]",
    )
  }
}
