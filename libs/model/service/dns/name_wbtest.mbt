///|
test "compressed names follow earlier suffixes and resume at the encoded boundary" {
  let first = Bytes::make(12, 0) + b"\x04TeSt\x00"
  let second = first + b"\x06SeRvEr\xc0\x0c"
  let data = second + b"\xc0\x12\x01\x00"
  let expected = b"\x06server\x04test\x00"
  assert_eq(read_name(data[:], 18), Some((expected, 27)))
  assert_eq(read_name(data[:], 27), Some((expected, 29)))
  assert_eq(read_name(data[:], 0), None)
  for tail in [b"\xc0", b"\xc0\x12", b"\xc0\x13", b"\xc0\x04", b"\x01x\xc0\x12"] {
    assert_eq(read_name((first + tail)[:], 18), None)
  }
}

///|
test "pointer indirection has a separate limit from expanded name length" {
  let mut data = Bytes::make(12, 0) + b"\x00"
  let mut last = 12
  for _ in 0..<16 {
    let next = data.length()
    data = data + Bytes::from_array([0xc0, last.to_byte()])
    last = next
  }
  assert_eq(read_name(data[:], last), Some((b"\x00", data.length())))
  let too_many = data + Bytes::from_array([0xc0, last.to_byte()])
  assert_eq(read_name(too_many[:], data.length()), None)
}
