///|
test "a mount directory without a separate volume cannot report root capacity" {
  let out : FixedArray[UInt64] = [0UL, 0UL, 0UL, 0UL]
  assert_true(space(b"/\x00", 0, [0UL, 0UL, 0UL]) != 0)
  assert_eq(space(b"/\x00", 0, out), 0)
  assert_true(out[2] <= out[1] && out[1] <= out[0])
  assert_true(space(b"/openlepus-missing-diagnostic-path\x00", 0, out) != 0)
  assert_true(space(b"/\x00", 1, out) != 0)
  assert_true(space(b"/proc/self\x00", 1, out) != 0)
  assert_true(snapshot().root is Some(_))
}
