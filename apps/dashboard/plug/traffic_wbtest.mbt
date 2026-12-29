///|
test "plug chart distinguishes decimal rates from binary transfer volumes" {
  assert_eq(rate(998.5), ("998.5", "kbps"))
  assert_eq(rate(1000.0), ("1.00", "Mbps"))
  assert_eq(rate(3210.0), ("3.21", "Mbps"))
  assert_eq(amount(0.0), "0.0 KiB")
  assert_eq(amount(1536.0), "1.5 KiB")
  assert_eq(amount(1048576.0), "1.00 MiB")
}
