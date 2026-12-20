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
    assert_eq(rescue_lease(key => env.get(key), named=false), Some((ip, None)))
  }
  // A retried ACK can report the unexpired remainder of the same lease.
  for lifetime in ["1", "58", "59", "60"] {
    env["lease"] = lifetime
    assert_eq(
      rescue_lease(key => env.get(key), named=false),
      Some(("10.0.2.35", None)),
    )
  }
  env["lease"] = "60"
  for field in ["interface", "serverid", "subnet", "lease", "ip"] {
    assert_eq(
      rescue_lease(
        key => if key == field { None } else { env.get(key) },
        named=false,
      ),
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
      ("lease", "0"),
      ("lease", "61"),
      ("lease", "-1"),
      ("lease", "1x"),
      ("lease", "999999999999999999999"),
      ("router", "10.0.2.15"),
      ("dns", "10.0.2.15"),
    ] {
    assert_eq(
      rescue_lease(
        key => if key == field { Some(value) } else { env.get(key) },
        named=false,
      ),
      None,
    )
  }
}

///|
test "the named peer requires a single DHCP resolver on the Rescue interface" {
  let env = {
    "interface": "eth0",
    "serverid": "10.0.2.15",
    "subnet": "255.255.255.0",
    "lease": "60",
    "ip": "10.0.2.32",
  }
  fn current() -> (String, String?)? {
    rescue_lease(key => env.get(key), named=true)
  }
  assert_eq(current(), None)
  for dns in ["", "10.0.2.2", "10.0.2.15 10.0.2.1", "10.0.2.15 10.0.2.15"] {
    env["dns"] = dns
    assert_eq(current(), None)
  }
  env["dns"] = "10.0.2.15"
  assert_eq(current(), Some(("10.0.2.32", Some("10.0.2.15"))))
  env["router"] = "10.0.2.15"
  assert_eq(current(), None)
}
