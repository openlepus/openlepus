///|
test "direct wired init accepts only the router role without firmware slots" {
  let router = Some("router")
  guard device_boot(router, None, None, None) is Some(boot) else {
    fail("expected wired profile")
  }
  guard boot.program is Router(launch) else { fail("expected network owner") }
  assert_eq(launch.executable, "/network")
  assert_true(launch.role is None && !launch.no_new_privs)
  assert_true(boot.serial is None)
  for
    role in [
      None,
      Some("client"),
      Some("lease"),
      Some("upstream"),
      Some("probe-client"),
      Some("probe-server"),
    ] {
    assert_true(device_boot(role, None, None, None) is None)
  }
  assert_true(device_boot(router, Some("A"), None, None) is None)
  assert_true(device_boot(router, None, Some("uboot"), None) is None)
  assert_true(device_boot(router, None, None, Some("1")) is None)
}

///|
test "the service probe is a verification peer only" {
  for role in ["probe-client", "probe-server"] {
    assert_true(lab_boot(Some(role), verify=false).program is Demo)
    guard lab_boot(Some(role), verify=true).program is Peer(peer) else {
      fail("expected probe peer")
    }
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
  assert_true(owner.role is None)
  for role in ["upstream", "client", "lease"] {
    let boot = lab_boot(Some(role))
    guard boot.program is Peer(peer) else { fail("expected peer") }
    assert_eq(peer.executable, "/lab")
    assert_true(peer.role is None)
    assert_true(boot.serial is Some(_))
  }
}
