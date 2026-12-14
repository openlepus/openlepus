///|
test "OLIM requires an exact signed length including padding" {
  let prefix = b"OLST\x01\x02\x00\x00\x00\x02\x00\x00virt-a64"
  let body = Bytes::make(488, 0)
  let header = prefix + b"OLIM" + body
  guard @rescue.Bundle::parse(header, 2304) is Some(layout) else {
    fail("missing layout")
  }
  assert_eq(layout.kernel, 513)
  assert_eq(layout.archive_offset, 1792)
  for length in [-1, 0, 2303, 2305, 50331648] {
    assert_true(@rescue.Bundle::parse(header, length) is None)
  }
  assert_true(@rescue.Bundle::parse(prefix + b"OLI2" + body, 2304) is None)
  assert_true(@rescue.Bundle::parse(b"", 2304) is None)
}
