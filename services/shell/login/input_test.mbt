///|
test "hidden login input edits, cancels and starts fresh" {
  let input = @login.Input::new()
  for b in b"abc\x7fD" {
    assert_true(input.feed(b) is Pending)
  }
  assert_true(input.feed(b'\r') is Submitted(b"abD"))
  assert_true(input.feed(b'\n') is Pending)
  input.feed(b'x') |> ignore
  assert_true(input.feed(b'\x03') is Cancelled)
  assert_true(input.feed(b'\n') is Invalid)
  assert_true(input.feed(b'\x04') is Cancelled)
}

///|
test "overflow and unsupported controls cannot submit a truncated value" {
  let input = @login.Input::new()
  for _ in 0..<129 {
    input.feed(b'x') |> ignore
  }
  input.feed(b'\x7f') |> ignore
  assert_true(input.feed(b'\n') is Invalid)
  input.feed(b'a') |> ignore
  input.feed(b'\x1b') |> ignore
  assert_true(input.feed(b'\n') is Invalid)
  input.feed(b'z') |> ignore
  assert_true(input.feed(b'\n') is Submitted(b"z"))
}
