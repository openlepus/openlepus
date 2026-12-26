///|
test "only a single supported FreeBSD LAN address is active" {
  for n in 1..<=3 {
    assert_eq(
      classify(1, 0x0a290001U + (n.reinterpret_as_uint() << 16), 0xffffff00U),
      n,
    )
  }
  assert_eq(classify(0, 0, 0), 0)
  for count in [-1, 2] {
    assert_eq(classify(count, 0x0a2a0001U, 0xffffff00U), -1)
  }
  assert_eq(classify(1, 0x0a2a0001U, 0xffff0000U), -1)
  assert_eq(classify(1, 0x0a2d0001U, 0xffffff00U), -1)
}
