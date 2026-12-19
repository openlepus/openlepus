///|
test "diagnostics do not claim service commands or marked WAN callbacks" {
  let args = ["/sbin/lepus", "status"]
  assert_true(select(args, _ => None) is Some(Status))
  for marker in ["OPENLEPUS_WAN_CLIENT_ID", "OPENLEPUS_WAN_INTERFACE"] {
    assert_true(
      select(args, key => if key == marker { Some("") } else { None }) is None,
    )
  }
  for
    name in [
      "manager", "network", "dnsd", "dhcpd", "ntpd", "httpd", "bound", "unknown",
    ] {
    assert_true(select(["/sbin/lepus", name], _ => None) is None)
  }
  assert_true(select(["/sbin/lepus", "free", "extra"], _ => None) is None)
}
