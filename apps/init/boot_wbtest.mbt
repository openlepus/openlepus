///|
test "direct wired init accepts only the router role without firmware slots" {
  let router = Some("router")
  guard device_boot(router, None, None, None) is Some(boot) else {
    fail("expected wired profile")
  }
  guard boot.program is Router(path) else { fail("expected network owner") }
  assert_eq(path, b"/network\x00")
  assert_true(boot.serial is None)
  for role in [None, Some("client"), Some("lease"), Some("upstream")] {
    assert_true(device_boot(role, None, None, None) is None)
  }
  assert_true(device_boot(router, Some("A"), None, None) is None)
  assert_true(device_boot(router, None, Some("uboot"), None) is None)
  assert_true(device_boot(router, None, None, Some("1")) is None)
}

///|
test "only lab init can start a simulated peer or accept serial commands" {
  assert_true(lab_boot(None).program is Demo)
  assert_true(lab_boot(Some("router")).program is Router(b"/lab\x00"))
  for role in ["upstream", "client", "lease"] {
    let boot = lab_boot(Some(role))
    assert_true(boot.program is Peer(b"/lab\x00"))
    assert_true(boot.serial is Some(_))
  }
}
