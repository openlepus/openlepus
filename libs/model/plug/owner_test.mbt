///|
test "each owner provides one WPA2 key and a separate PIN before services start" {
  assert_true(@plug.valid_owner(b"abcdef1234567890abcdef12\n012345\n"))
  assert_true(@plug.valid_owner(b"1234567890abcdef12345678\n999999\n"))
  for
    bad in [
      b"", b"abcdef1234567890abcdef12\n012345", b"abcdef1234567890abcdef12\n012345\nX",
      b"abcdef1234567890abcdef1g\n012345\n", b"abcdef1234567890abcdef12 012345\n",
      b"abcdef1234567890abcdef12\n01234a\n", b"abcdef1234567890abcdef12\n012345 ",
    ] {
    assert_false(@plug.valid_owner(bad))
  }
}

///|
test "stop an overlapping upstream including wider and narrower prefixes" {
  assert_false(@plug.hotspot_overlap(0U, 0U))
  assert_false(@plug.hotspot_overlap(0xc0000301U, 0xffffff00U))
  assert_true(@plug.hotspot_overlap(0xc0000301U, 0xfffffe00U))
  assert_true(@plug.hotspot_overlap(0xc0000281U, 0xffffff80U))
}
