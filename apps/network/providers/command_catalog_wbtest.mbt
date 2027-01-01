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
  for role in ["network", "manager", "dhcpd", "dnsd", "ntpd", "httpd"] {
    assert_eq(@production.dispatch(role, [], (_, _) => false), Some(64))
    assert_eq(@maintenance.dispatch(role, [], (_, _) => false), Some(64))
  }
  assert_eq(@maintenance.dispatch("uptime", [], (_, _) => false), Some(0))
  assert_eq(
    @maintenance.dispatch("cat", ["/etc/shadow"], (_, _) => false),
    Some(2),
  )
  assert_eq(@maintenance.dispatch("ip", ["write"], (_, _) => false), Some(2))
}

///|
test "WAN callback markers cannot select generated commands" {
  assert_true(
    @provider_runtime.service_candidate(
      "dhcpd",
      ["arg"],
      ["/sbin/dhcpd", "arg"],
      _ => None,
    ),
  )
  assert_false(
    @provider_runtime.service_candidate(
      "dnsd",
      ["arg"],
      ["/sbin/dhcpd", "arg"],
      _ => None,
    ),
  )
  assert_false(
    @provider_runtime.service_candidate("dhcpd", [], ["/sbin/dhcpd", "arg"], _ => {
      None
    }),
  )
  assert_false(
    @provider_runtime.service_candidate(
      "dhcpd",
      ["arg"],
      ["/sbin/dhcpd", "arg"],
      _ => Some("partial"),
    ),
  )
}

///|
async test "maintenance uses the command name and rejects marked WAN callbacks" {
  assert_eq(
    @provider_runtime.direct_selector(["/bin/lsh"], _ => None),
    Some(("lsh", [])),
  )
  assert_eq(
    @provider_runtime.direct_selector(["-lsh"], _ => None),
    Some(("-lsh", [])),
  )
  assert_eq(
    @provider_runtime.direct_selector(["/bin/lsh", "--invalid"], _ => None),
    Some(("lsh", ["--invalid"])),
  )
  for
    (path, name) in [
      ("/sbin/lepus", "lepus"),
      ("/bin/lepus-shell", "lepus-shell"),
    ] {
    assert_eq(
      @provider_runtime.direct_selector([path], _ => None),
      Some((name, [])),
    )
    assert_eq(@maintenance.dispatch(name, [], (_, _) => false), None)
  }
  assert_eq(
    @provider_runtime.direct_selector(["/bin/status", "--bad"], _ => None),
    Some(("status", ["--bad"])),
  )
  assert_eq(@provider_runtime.direct_selector([], _ => None), None)
  assert_eq(
    @provider_runtime.direct_selector(["/sbin/dhcpd", "shell"], _ => None),
    Some(("dhcpd", ["shell"])),
  )
  for marker in ["OPENLEPUS_WAN_CLIENT_ID", "OPENLEPUS_WAN_INTERFACE"] {
    for args in [["/bin/lsh"], ["-lsh"]] {
      assert_eq(
        @provider_runtime.direct_selector(args, name => {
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
}
