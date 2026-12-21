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
    assert_eq(
      rescue_lease(key => env.get(key), named=false).value,
      Some((ip, None)),
    )
  }
  // A retried ACK can report the unexpired remainder of the same lease.
  for lifetime in ["1", "58", "59", "60"] {
    env["lease"] = lifetime
    assert_eq(
      rescue_lease(key => env.get(key), named=false).value,
      Some(("10.0.2.35", None)),
    )
  }
  env["lease"] = "60"
  for field in ["interface", "serverid", "subnet", "lease", "ip"] {
    assert_eq(
      rescue_lease(
        key => if key == field { None } else { env.get(key) },
        named=false,
      ).value,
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
      ).value,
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
    rescue_lease(key => env.get(key), named=true).value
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

///|
test "recovery callback diagnostics identify rejected fields without their values" {
  let env = {
    "interface": "eth0",
    "serverid": "10.0.2.15",
    "subnet": "255.255.255.0",
    "lease": "58",
    "ip": "10.0.2.32",
    "dns": "10.0.2.15",
  }
  let valid = rescue_lease(key => env.get(key), named=true)
  assert_eq(valid.rejected, [])
  assert_eq(
    valid.diagnostic("renew"),
    "lease-check renew rejected=none lifetime=58",
  )
  for
    field in ["lease", "interface", "serverid", "subnet", "router", "dns", "ip"] {
    let result = rescue_lease(
      key => {
        if key == field {
          Some("private-value\nsecret")
        } else {
          env.get(key)
        }
      },
      named=true,
    )
    assert_eq(result.value, None)
    assert_eq(result.rejected, [field])
    assert_eq(
      result.diagnostic("renew"),
      "lease-check renew rejected=\{field} lifetime=" +
      (if field == "lease" { "unavailable" } else { "58" }),
    )
  }
  let missing = rescue_lease(_ => None, named=true)
  assert_eq(missing.value, None)
  assert_eq(missing.rejected, [
    "lease", "interface", "serverid", "subnet", "dns", "ip",
  ])
  assert_eq(
    missing.diagnostic("bound"),
    "lease-check bound rejected=lease,interface,serverid,subnet,dns,ip lifetime=unavailable",
  )
  for duration in ["0", "61"] {
    env["lease"] = duration
    let invalid = rescue_lease(key => env.get(key), named=true)
    assert_eq(invalid.value, None)
    assert_eq(
      invalid.diagnostic("renew"),
      "lease-check renew rejected=lease lifetime=\{duration}",
    )
  }
}
