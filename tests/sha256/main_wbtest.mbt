///|
test "nanoseconds retain three decimal millisecond places" {
  assert_eq(milliseconds(0UL), "0.000")
  assert_eq(milliseconds(499UL), "0.000")
  assert_eq(milliseconds(999UL), "0.001")
  assert_eq(milliseconds(1000UL), "0.001")
  assert_eq(milliseconds(123456789UL), "123.457")
}
