///|
test "update format rejects a different board, missing bytes and bad sizes" {
  let header = b"OLST\x00\x02\x00\x00\x00\x02\x00\x00"
  let content = Bytes::make(492, b'\x00') + b"MZ" + Bytes::make(1022, b'\x00')
  let good = header + b"virt-a64" + content
  assert_true(valid_package(good))
  assert_false(valid_package(b""))
  assert_false(valid_package(good[:1535].to_owned()))
  assert_false(valid_package(good + b"x"))
  assert_false(valid_package(header + b"virt-x64" + content))
  assert_false(valid_package(b"OLST\xff\xff\xff\xff" + good[8:].to_owned()))
}
