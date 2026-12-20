///|
test "the controller starts HTTPS in its manager executable on each Linux image" {
  let env = router_env()
  let args = ["/router", "httpd", "10.42.0.1"]
  for path in ["/network", "/lab"] {
    let owner = [path]
    assert_eq(
      httpd_address(args, owner, key => env.get(key), () => None),
      Some(args[2]),
    )
  }
  // An installed system has the same /lab owner as the simulation.
  env["OPENLEPUS_SLOT"] = "A"
  env["OPENLEPUS_BOOT"] = "uboot"
  env["OPENLEPUS_TRY"] = "1"
  assert_eq(
    httpd_address(args, ["/lab"], key => env.get(key), () => None),
    Some(args[2]),
  )
  for
    layout in [
      Layout::Separate,
      Family,
      Single,
      SeparateInit,
      FamilyInit,
      SingleInit,
    ] {
    let owner = [layout.spec(Network).executable, "network"]
    let worker = [layout.spec(Manager).executable, "httpd", args[2]]
    assert_eq(
      httpd_address(worker, owner, key => env.get(key), () => Some(layout)),
      Some(args[2]),
    )
    assert_eq(
      httpd_address(worker, owner, key => env.get(key), () => None),
      None,
    )
    assert_eq(
      httpd_address(args, owner, key => env.get(key), () => Some(layout)),
      None,
    )
  }
}

///|
test "board HTTPS uses its own path and the exact controller command" {
  let env = router_env()
  let get = key => env.get(key)
  let owner = ["/sbin/network"]
  let args = ["/sbin/httpd", "10.42.0.1"]
  assert_eq(
    httpd_address(args, owner, get, () => Some(Board)),
    Some("10.42.0.1"),
  )
  assert_eq(
    httpd_address(args, owner, get, () => Some(Installed)),
    Some("10.42.0.1"),
  )
  assert_eq(
    httpd_address(args, ["/sbin/network", "network"], get, () => Some(Installed)),
    None,
  )
  assert_eq(httpd_address(args, owner, get, () => Some(Single)), None)
  assert_eq(
    httpd_address(args, ["/sbin/network", "network"], get, () => Some(Board)),
    None,
  )
  assert_eq(
    httpd_address(["/sbin/httpd", "httpd", "10.42.0.1"], owner, get, () => {
      Some(Board)
    }),
    None,
  )
  assert_eq(
    httpd_address(["/sbin/manager", "httpd", "10.42.0.1"], owner, get, () => {
      Some(Board)
    }),
    None,
  )
  env["OPENLEPUS_WAN_CLIENT_ID"] = "partial"
  assert_eq(httpd_address(args, owner, get, () => Some(Board)), None)
}

///|
test "HTTPS rejects peers, callbacks, other launchers and malformed commands" {
  let env = router_env()
  let get = key => env.get(key)
  let owner = ["/sbin/lepus", "network"]
  let args = ["/sbin/lepus", "httpd", "10.42.0.1"]
  for
    cmd in [
      ["/sbin/lepus", "manager"],
      ["/sbin/lepus", "network", "extra"],
      ["/sbin/lepus-net", "network"],
      ["/network", "bound"],
      ["/router"],
      ["/lab"],
    ] {
    assert_eq(httpd_address(args, cmd, get, () => Some(Single)), None)
  }
  for
    cmd in [
      ["/sbin/lepus", "manager", "10.42.0.1"],
      ["/sbin/lepus", "https", "10.42.0.1"],
      ["/sbin/lepus", "dnsd", "10.42.0.1"],
      ["/sbin/lepus", "dhcpd", "10.42.0.1"],
      ["/sbin/lepus", "httpd"],
      ["/sbin/lepus", "httpd", "10.42.0.1:80"],
      ["/sbin/lepus", "httpd", "1.2.3.004"],
      args + ["extra"],
    ] {
    assert_eq(httpd_address(cmd, owner, get, () => Some(Single)), None)
  }
  for key in ["OPENLEPUS_WAN_CLIENT_ID", "OPENLEPUS_WAN_INTERFACE"] {
    env[key] = "1"
    assert_eq(httpd_address(args, owner, get, () => Some(Single)), None)
    env.remove(key)
  }
  env["OPENLEPUS_ROLE"] = "client"
  assert_eq(
    httpd_address(["/router", "httpd", "10.42.0.1"], ["/lab"], get, () => None),
    None,
  )
}
