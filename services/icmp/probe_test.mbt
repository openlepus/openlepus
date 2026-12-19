///|
async test "IPv4 loopback responds to a native echo probe" {
  let result = @icmp.probe("127.0.0.1")
  assert_true(result is Reply(_))
}

///|
async test "invalid destinations are errors, not missed replies" {
  for target in ["", "invalid", "127.0.0.999", "127.0.0.1\u0000"] {
    assert_true(
      try {
        @icmp.probe(target) |> ignore
        false
      } catch {
        _ => true
      },
    )
  }
}
