///|
test "block counts convert independently without wrapping" {
  let max = 0xffffffffffffffffUL
  assert_eq(block_space(max, 1, 0, 0).total_bytes, 0UL)
  assert_eq(block_space(3, 2, 1, 4096).available_bytes, 4096UL)
  for (a, b, c) in [(max, 1UL, 1UL), (1UL, max, 1UL), (1UL, 1UL, max)] {
    try block_space(a, b, c, 2) catch {
      _ => continue
    } noraise {
      _ => fail("overflow accepted")
    }
  }
}
