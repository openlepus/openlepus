///|
async test "generated shell entries respect the selected profile" {
  assert_eq(@production.dispatch("lsh", [], (_, _) => false), None)
  assert_eq(@production.dispatch("-lsh", [], (_, _) => false), None)
  assert_eq(
    @maintenance.dispatch("lsh", ["--invalid"], (_, _) => false),
    Some(2),
  )
  assert_eq(
    @maintenance.dispatch("-lsh", ["--invalid"], (_, _) => false),
    Some(2),
  )
  assert_eq(@maintenance.dispatch("unknown", [], (_, _) => false), None)
  assert_eq(@production.dispatch("uptime", [], (_, _) => false), None)
  assert_eq(@maintenance.dispatch("uptime", [], (_, _) => false), Some(0))
  assert_eq(
    @maintenance.dispatch("cat", ["/etc/shadow"], (_, _) => false),
    Some(2),
  )
  assert_eq(@maintenance.dispatch("ip", ["write"], (_, _) => false), Some(2))
}

///|
test "WAN callback markers cannot select generated commands" {
  assert_eq(command_invocation(["/bin/lsh"], _ => None), Some(("lsh", [])))
  assert_eq(command_invocation(["-lsh"], _ => None), Some(("-lsh", [])))
  assert_eq(
    command_invocation(["/bin/status", "--bad"], _ => None),
    Some(("status", ["--bad"])),
  )
  assert_eq(
    command_invocation(["/sbin/lepus", "shell"], _ => None),
    Some(("lsh", [])),
  )
  assert_eq(
    command_invocation(["/sbin/dhcpd", "shell"], _ => None),
    Some(("dhcpd", ["shell"])),
  )
  for marker in ["OPENLEPUS_WAN_CLIENT_ID", "OPENLEPUS_WAN_INTERFACE"] {
    assert_eq(
      command_invocation(["/bin/lsh"], name => {
        if name == marker {
          Some("marked")
        } else {
          None
        }
      }),
      None,
    )
  }
}
