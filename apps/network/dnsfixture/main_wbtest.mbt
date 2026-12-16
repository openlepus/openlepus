///|
test "the host fixture accepts only decimal unprivileged loopback ports" {
  assert_eq(loopback("1024").to_string(), "127.0.0.1:1024")
  assert_eq(loopback("65535").to_string(), "127.0.0.1:65535")
  for
    invalid in [
      "", "0", "53", "1023", "65536", "-1024", "01024", "1.2.3.4:8080", "8192\n",
    ] {
    try loopback(invalid) catch {
      _ => ()
    } noraise {
      _ => fail("invalid port accepted")
    }
  }
}
