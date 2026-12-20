///|
test "only a verified root credential authorizes the session" {
  let session = @login.Session::new()
  for byte in b"root" {
    assert_true(session.feed(byte) is Wait)
  }
  assert_true(session.feed(b'\r') is PasswordPrompt)
  assert_true(session.feed(b'\n') is Wait)
  for byte in b"secret" {
    assert_true(session.feed(byte) is Wait)
  }
  assert_true(session.feed(b'\n') is Check(b"secret", true))
  assert_true(session.feed(b'x') is Wait)
  assert_true(session.verified(true, 100L) is Accepted)
  assert_true(session.verified(true, 101L) is Wait)
}

///|
test "invalid usernames and failed credentials cannot skip the retry delay" {
  let session = @login.Session::new()
  for byte in b"wrong\n" {
    session.feed(byte) |> ignore
  }
  for byte in b"secret" {
    session.feed(byte) |> ignore
  }
  assert_true(session.feed(b'\n') is Check(b"secret", false))
  assert_true(session.verified(true, 100L) is Wait)
  assert_true(session.feed(b'\x03') is Wait)
  assert_true(session.tick(2099L) is Wait)
  assert_true(session.tick(2100L) is RetryPrompt)
  for byte in b"root\n" {
    session.feed(byte) |> ignore
  }
  assert_true(session.feed(b'\n') is Check(b"", false))
  assert_true(session.verified(true, 2100L) is Wait)
  assert_true(session.tick(4099L) is Wait)
  assert_true(session.tick(4100L) is RetryPrompt)
  assert_true(session.feed(b'\x04') is Closed)
}
