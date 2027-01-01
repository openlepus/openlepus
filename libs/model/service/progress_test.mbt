///|
test "a DNS timeout only counts within the observation window" {
  assert_false(@service.dns_timeout_timely(-1L, 499L))
  assert_false(@service.dns_timeout_timely(10000L, 9999L))
  assert_false(@service.dns_timeout_timely(10000L, 10499L))
  assert_true(@service.dns_timeout_timely(10000L, 10500L))
  assert_true(@service.dns_timeout_timely(10000L, 11000L))
  assert_false(@service.dns_timeout_timely(10000L, 11001L))
}

///|
test "DNS observations cannot continue across a reversed clock" {
  let last = 9223372036854775807L
  assert_false(@service.dns_watch_interval(last, -9223372036854773809L))
  assert_false(@service.dns_watch_interval(-1L, 1999L))
  assert_true(@service.dns_watch_interval(last - 2000L, last))
  assert_true(@service.dns_watch_interval(last - 32000L, last))
  assert_false(@service.dns_watch_interval(last - 32001L, last))
}
