///|
test "the controller starts HTTPS in its manager executable on each Linux image" {
  let env = router_env()
  let args = ["/router", "https", "10.42.0.1"]
  for path in ["/network", "/lab"] {
    let owner = [path]
    assert_eq(
      https_address(args, owner, key => env.get(key), () => None),
      Some(args[2]),
    )
  }
  // An installed system has the same /lab owner as the simulation.
  env["OPENLEPUS_SLOT"] = "A"
  env["OPENLEPUS_BOOT"] = "uboot"
  env["OPENLEPUS_TRY"] = "1"
  assert_eq(
    https_address(args, ["/lab"], key => env.get(key), () => None),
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
    let worker = [layout.spec(Manager).executable, "https", args[2]]
    assert_eq(
      https_address(worker, owner, key => env.get(key), () => Some(layout)),
      Some(args[2]),
    )
    assert_eq(
      https_address(worker, owner, key => env.get(key), () => None),
      None,
    )
    assert_eq(
      https_address(args, owner, key => env.get(key), () => Some(layout)),
      None,
    )
  }
}

///|
test "HTTPS rejects peers, callbacks, other launchers and malformed commands" {
  let env = router_env()
  let get = key => env.get(key)
  let owner = ["/sbin/lepus", "network"]
  let args = ["/sbin/lepus", "https", "10.42.0.1"]
  for
    cmd in [
      ["/sbin/lepus", "manager"],
      ["/sbin/lepus", "network", "extra"],
      ["/sbin/lepus-net", "network"],
      ["/network", "bound"],
      ["/router"],
      ["/lab"],
    ] {
    assert_eq(https_address(args, cmd, get, () => Some(Single)), None)
  }
  for
    cmd in [
      ["/sbin/lepus", "manager", "10.42.0.1"],
      ["/sbin/lepus", "https"],
      ["/sbin/lepus", "https", "10.42.0.1:80"],
      ["/sbin/lepus", "https", "1.2.3.004"],
      args + ["extra"],
    ] {
    assert_eq(https_address(cmd, owner, get, () => Some(Single)), None)
  }
  for key in ["OPENLEPUS_WAN_CLIENT_ID", "OPENLEPUS_WAN_INTERFACE"] {
    env[key] = "1"
    assert_eq(https_address(args, owner, get, () => Some(Single)), None)
    env.remove(key)
  }
  env["OPENLEPUS_ROLE"] = "client"
  assert_eq(
    https_address(["/router", "https", "10.42.0.1"], ["/lab"], get, () => None),
    None,
  )
}
