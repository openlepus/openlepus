///|
test "direct wired init accepts only the router role without firmware slots" {
  let router = Some("router")
  guard device_boot(router, None, None, None) is Some(boot) else {
    fail("expected wired profile")
  }
  guard boot.program is Router(launch) else { fail("expected network owner") }
  assert_eq(launch.executable, "/network")
  assert_true(launch.role is None && launch.no_new_privs)
  assert_eq(boot.manager.executable, "/router")
  assert_true(boot.manager.role is None && !boot.manager.no_new_privs)
  assert_true(boot.serial is None)
  for
    role in [
      None,
      Some("client"),
      Some("lease"),
      Some("upstream"),
      Some("probe-client"),
      Some("rescue-client"),
      Some("probe-server"),
    ] {
    assert_true(device_boot(role, None, None, None) is None)
  }
  assert_true(device_boot(router, Some("A"), None, None) is None)
  assert_true(device_boot(router, None, Some("uboot"), None) is None)
  assert_true(device_boot(router, None, None, Some("1")) is None)
}

///|
test "an explicit role pair keeps the direct board and no lab commands" {
  let owner : Launch = {
    executable: "/sbin/lepus-net",
    role: Some("network"),
    no_new_privs: true,
  }
  let manager = {
    ..owner,
    executable: "/sbin/lepus-system",
    role: Some("manager"),
  }
  let pair = (owner, manager)
  guard device_boot(Some("router"), None, None, None, pair~) is Some(boot) &&
    boot.program is Router(network) else {
    fail("missing wired role pair")
  }
  assert_eq(network.executable, owner.executable)
  assert_eq(network.role, owner.role)
  assert_eq(boot.manager.executable, manager.executable)
  assert_eq(boot.manager.role, manager.role)
  assert_true(network.no_new_privs && boot.manager.no_new_privs)
  assert_true(boot.serial is None)
  assert_true(device_boot(Some("client"), None, None, None, pair~) is None)
  assert_true(device_boot(Some("router"), Some("A"), None, None, pair~) is None)
}

///|
test "installed system init requires explicit services and complete system markers" {
  let owner : Launch = {
    executable: "/sbin/network",
    role: None,
    no_new_privs: true,
  }
  let manager = { ..owner, executable: "/sbin/manager", no_new_privs: false, }
  let pair = (owner, manager)
  assert_true(
    installed_boot(Some("router"), Some("R"), None, Some("0"), pair) is Some(_),
  )
  for slot in ["A", "B"] {
    for medium in [None, Some("uboot")] {
      for trial in ["0", "1"] {
        guard installed_boot(
            Some("router"),
            Some(slot),
            medium,
            Some(trial),
            pair,
          )
          is Some(boot) &&
          boot.program is Router(network) else {
          fail("installed system profile missing")
        }
        assert_eq(network.executable, owner.executable)
        assert_eq(boot.manager.executable, manager.executable)
        assert_true(boot.serial is None && network.no_new_privs)
      }
    }
  }
  for
    (role, slot, medium, trial) in [
      (Some("router"), None, None, None),
      (Some("router"), Some("R"), None, Some("1")),
      (Some("router"), Some("R"), Some("uboot"), Some("0")),
      (Some("router"), Some("A"), None, None),
      (Some("router"), Some("A"), Some("efi"), Some("1")),
      (Some("router"), Some("A"), Some("uboot"), Some("2")),
      (Some("client"), Some("A"), None, Some("0")),
      (None, Some("A"), Some("uboot"), Some("1")),
    ] {
    assert_true(installed_boot(role, slot, medium, trial, pair) is None)
  }
}

///|
test "only the verified Rescue client takes over the peer console" {
  for role in ["probe-client", "probe-server", "rescue-client"] {
    assert_true(lab_boot(Some(role), verify=false).program is Demo)
    let boot = lab_boot(Some(role), verify=true)
    assert_eq(boot.serial is None, role == "rescue-client")
    guard boot.program is Peer(peer) else { fail("expected probe peer") }
    assert_eq(peer.executable, "/lab")
    assert_true(peer.role is None)
  }
}

///|
test "only lab init can start a simulated peer or accept serial commands" {
  assert_true(lab_boot(None).program is Demo)
  guard lab_boot(Some("router")).program is Router(owner) else {
    fail("expected owner")
  }
  assert_eq(owner.executable, "/lab")
  assert_true(owner.role is None && owner.no_new_privs)
  for role in ["upstream", "client", "lease"] {
    let boot = lab_boot(Some(role))
    guard boot.program is Peer(peer) else { fail("expected peer") }
    assert_eq(peer.executable, "/lab")
    assert_true(peer.role is None)
    assert_true(boot.serial is Some(_))
  }
}
