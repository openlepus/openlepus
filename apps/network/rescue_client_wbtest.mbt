///|
test "the recovery peer accepts only a complete local-only lease" {
  let env = {
    "interface": "eth0",
    "serverid": "10.0.2.15",
    "subnet": "255.255.255.0",
    "lease": "60",
  }
  for last in 32..<36 {
    let ip = "10.0.2.\{last}"
    env["ip"] = ip
    assert_eq(rescue_lease(key => env.get(key)), Some(ip))
  }
  for field in ["interface", "serverid", "subnet", "lease", "ip"] {
    assert_eq(
      rescue_lease(key => if key == field { None } else { env.get(key) }),
      None,
    )
  }
  for
    (field, value) in [
      ("ip", "10.0.2.31"),
      ("ip", "10.0.2.36"),
      ("serverid", "10.0.2.2"),
      ("interface", "eth1"),
      ("subnet", "255.0.0.0"),
      ("lease", "59"),
      ("router", "10.0.2.15"),
      ("dns", "10.0.2.15"),
    ] {
    assert_eq(
      rescue_lease(key => if key == field { Some(value) } else { env.get(key) }),
      None,
    )
  }
}
