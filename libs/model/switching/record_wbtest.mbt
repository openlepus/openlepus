///|
test "bad final port cannot partially restore even when the checksum is valid" {
  let s = Switch::new(expiry_ms=100L)
  let data = s.record(1)
  store16(data, 8, 0)
  store16(data, 90, 4095)
  store32(data, 108, checksum(data, 108))
  assert_false(s.restore(data))
  assert_eq(s.forward(1, 1L, 2L, 0L), 30)
}
