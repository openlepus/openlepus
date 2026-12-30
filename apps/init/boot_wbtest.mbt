///|
test "only a matching device manifest with no inherited service selection starts native roles" {
  for layout in [@profile.Layout::Board, Installed] {
    guard native_pair(layout, Some(layout), None) is Some((network, manager)) else {
      fail("missing native pair")
    }
    assert_eq(network.executable, "/sbin/network")
    assert_eq(manager.executable, "/sbin/manager")
    assert_true(network.role is None && manager.role is None)
    assert_true(network.no_new_privs && manager.no_new_privs)
    for
      inherited in ["", "combined", "split", "dhcp", "dns", "native", "unknown"] {
      assert_true(native_pair(layout, Some(layout), Some(inherited)) is None)
    }
    for
      manifest in [
        None,
        Some(@profile.Layout::Board),
        Some(Installed),
        Some(Single),
        Some(SeparateInit),
      ] {
      if manifest != Some(layout) {
        assert_true(native_pair(layout, manifest, None) is None)
      }
    }
  }
  assert_true(native_pair(Single, Some(Single), None) is None)
}

///|
test "direct wired init accepts only the router role without firmware slots" {
  let pair = fixture_pair()
  let router = Some("router")
  guard wired_boot(pair, router, Some(Direct)) is Some(boot) else {
    fail("expected wired profile")
  }
  guard boot.program is Router(launch) else { fail("expected network owner") }
  assert_eq(boot.hostname(device=true), b"openlepus-router")
  assert_eq(boot.hostname(device=false), b"openlepus-virt")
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
    assert_true(wired_boot(pair, role, Some(Direct)) is None)
  }
  assert_true(wired_boot(pair, router, None) is None)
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
  guard wired_boot(pair, Some("router"), Some(Direct)) is Some(boot) &&
    boot.program is Router(network) else {
    fail("missing wired role pair")
  }
  assert_eq(network.executable, owner.executable)
  assert_eq(network.role, owner.role)
  assert_eq(boot.manager.executable, manager.executable)
  assert_eq(boot.manager.role, manager.role)
  assert_true(network.no_new_privs && boot.manager.no_new_privs)
  assert_true(boot.serial is None)
  assert_true(wired_boot(pair, Some("client"), Some(Direct)) is None)
  assert_true(wired_boot(pair, Some("router"), None) is None)
}

///|
test "only the router can start admitted system and recovery roles" {
  guard native_pair(Installed, Some(Installed), None) is Some(pair) else {
    fail("missing installed pair")
  }
  for
    context in [
      @model.BootContext::EfiRecovery,
      Installed(Efi, A, false),
      Installed(UBoot, B, true),
    ] {
    guard wired_boot(pair, Some("router"), Some(context)) is Some(boot) &&
      boot.program is Router(network) else {
      fail("installed system profile missing")
    }
    assert_eq(network.executable, "/sbin/network")
    assert_eq(boot.manager.executable, "/sbin/manager")
    assert_true(boot.serial is None && network.no_new_privs)
    for role in [None, Some("client")] {
      assert_true(wired_boot(pair, role, Some(context)) is None)
    }
  }
  assert_true(wired_boot(pair, Some("router"), None) is None)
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

///|
test "only an isolated client can request a relay lease checkpoint" {
  for uplink in [false, true] {
    assert_true(peer_command("renew-lan", true, Some("client"), uplink))
    assert_false(peer_command("renew-lan", false, Some("client"), uplink))
    for role in [None, Some("router"), Some("upstream"), Some("lease")] {
      assert_false(peer_command("renew-lan", true, role, uplink))
    }
    for
      command in ["uplink-off", "uplink-next", "uplink-first", "uplink-reject"] {
      assert_eq(peer_command(command, true, Some("upstream"), uplink), uplink)
      assert_false(peer_command(command, false, Some("upstream"), uplink))
      assert_false(peer_command(command, true, Some("client"), uplink))
    }
  }
  assert_false(peer_command("other", true, Some("client"), true))
}
