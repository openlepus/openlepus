///|
test "per-build credential verifies only its exact generated secret" {
  let secret = b"0123456789abcdef0123456789abcdef0123456789abcdef"
  let salt = b"0123456789abcdef"
  let record = @login.credential(secret[:], salt[:]).unwrap()
  assert_true(@login.verify(secret[:], record))
  assert_false(
    @login.verify(
      b"1123456789abcdef0123456789abcdef0123456789abcdef"[:],
      record,
    ),
  )
  assert_false(@login.verify(b"0123456789abcdef"[:], record))
  assert_false(@login.verify(secret[:], "$2b$31$invalid"))
  assert_true(@login.credential(secret[:], b"short"[:]) is None)
  assert_true(@login.credential(b"invalid"[:], salt[:]) is None)
}

///|
test "credential record interoperates with libxcrypt" {
  let secret = b"0123456789abcdef0123456789abcdef0123456789abcdef"
  let record = "$2b$10$......................uWWGcPHfUuOoqQFXdXIu9UuT0Oay74."
  assert_eq(@login.credential(secret[:], Bytes::make(16, 0)[:]), Some(record))
  assert_true(@login.verify(secret[:], record))
}
