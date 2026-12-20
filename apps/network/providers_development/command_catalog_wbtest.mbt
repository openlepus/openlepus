///|
async test "development catalog dispatches commands and retains service admission" {
  assert_eq(
    @development.dispatch("lsh", ["--invalid"], (_, _) => false),
    Some(2),
  )
  assert_eq(@development.dispatch("unknown", [], (_, _) => false), None)
  assert_eq(@development.dispatch("uptime", [], (_, _) => false), Some(0))
  for role in ["network", "manager", "httpd", "dhcpd", "dnsd", "ntpd"] {
    assert_eq(@development.dispatch(role, [], (_, _) => false), Some(64))
  }
}
