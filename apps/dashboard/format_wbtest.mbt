///|
test "memory values retain units across range boundaries" {
  assert_eq(memory(0UL), "0 B")
  assert_eq(memory(1024UL), "1.00 KiB")
  assert_eq(memory(1048576UL), "1.00 MiB")
  assert_eq(memory(8589934592UL), "8.00 GiB")
  assert_eq(memory(18446744073709551615UL), "17179869184.00 GiB")
}

///|
test "WAN rates distinguish measured idle, tiny rates and decimal unit boundaries" {
  assert_eq(bitrate(0.0), ("0", "bit/s"))
  assert_eq(bitrate(0.001), ("<0.01", "bit/s"))
  assert_eq(bitrate(999.994), ("999.99", "bit/s"))
  assert_eq(bitrate(999.996), ("1.00", "kbit/s"))
  assert_eq(bitrate(63720000.0), ("63.72", "Mbit/s"))
  assert_eq(bitrate(2500000000.0), ("2.50", "Gbit/s"))
}

///|
test "uptime rolls over at midnight" {
  assert_eq(duration(125UL), "00:02:05")
  assert_eq(duration(86399UL), "23:59:59")
  assert_eq(duration(86401UL), "1 天 00:00:01")
}

///|
test "English uptime keeps singular and plural days distinct" {
  locale.val = En
  defer {
    locale.val = ZhCN
  }
  assert_eq(duration(86401UL), "1 day 00:00:01")
  assert_eq(duration(172801UL), "2 days 00:00:01")
}
