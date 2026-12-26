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

///|
test "boot slots require OLIM and place the archive after the last kernel sector" {
  let tail = b"\x00\x02\x00\x00virt-a64OLIM" + Bytes::make(488, 0)
  for
    pair in [
      (b"\x01\x00\x00\x00", 2),
      (b"\x00\x02\x00\x00", 2),
      (b"\x01\x02\x00\x00", 3),
      (b"\x00\x00\x00\x01", 32769),
    ] {
    guard @rescue.Bundle::slot(b"OLST" + pair.0 + tail) is Some(layout) else {
      fail("rejected valid slot")
    }
    assert_eq(
      layout.archive_offset,
      @rescue.SIGNATURE_BYTES + pair.1 * @rescue.SECTOR_BYTES,
    )
  }
  assert_true(@rescue.Bundle::slot(b"OLST\x01\x00\x00\x01" + tail) is None)
  let legacy = b"OLST\x01\x00\x00\x00\x00\x02\x00\x00virt-a64" +
    Bytes::make(492, 0)
  assert_true(@rescue.Bundle::slot(legacy) is None)
  assert_true(@rescue.Bundle::update(legacy, 1792) is Some(_))
}
