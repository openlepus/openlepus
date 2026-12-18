///|
test "the HTTPS role requires a specific IPv4 address" {
  assert_eq(listener("192.0.2.1").to_string(), "192.0.2.1:443")
  for
    invalid in [
      "", "0.0.0.0", "127.0.0.1", "::", "224.0.0.1", "255.255.255.255", "192.0.2.1:80",
    ] {
    try listener(invalid) catch {
      _ => ()
    } noraise {
      _ => fail("unexpected listener")
    }
  }
}
