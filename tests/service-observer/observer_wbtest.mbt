///|
test "only single admits a real provider and only Direct admits fixture intent" {
  for layout in [b"separate", b"family", b"single"] {
    assert_true(profile(layout, None) is Some(Fixtures))
    assert_true(profile(layout + b"-init", Some("combined")) is Some(Direct))
    assert_true(profile(layout + b"-init", Some("native")) is None)
  }
  assert_true(profile(b"family", Some("dns")) is None)
  assert_true(profile(b"single\x00", None) is None)
  assert_true(profile(b"single", Some("split")) is None)
  for line in [b"disable-dhcp", b"enable-dhcp", b"stale-dhcp", b"change-dhcp"] {
    assert_true(Direct.command(line) is Some(Intent))
    assert_true(Fixtures.command(line) is None)
  }
  assert_true(Direct.command(b"snapshot-disabled") is Some(Snapshot(true)))
  assert_true(Fixtures.command(b"snapshot-disabled") is None)
  assert_true(Direct.command(b"kill-manager") is None)
  assert_true(Fixtures.command(b"restart") is Some(Interrupt(MANAGER)))
}

///|
test "real profiles can only observe and interrupt their own workers" {
  for name in ["native", "dhcp", "dns"] {
    let plan = profile(b"single", Some(name)).unwrap()
    assert_true(plan.command(b"snapshot") is Some(Snapshot(false)))
    assert_eq(
      plan.command(b"kill-dhcp") is Some(Interrupt(DHCP)),
      name != "dns",
    )
    assert_eq(plan.command(b"kill-dns") is Some(Interrupt(DNS)), name != "dhcp")
    for
      line in [
        b"restart", b"kill-owner", b"reboot", b"disable-dhcp", b"duplicate-owner",
        b"snapshot-disabled", b"kill-dns\x00", b"wan-status",
      ] {
      assert_true(plan.command(line) is None)
    }
  }
}

///|
test "a shared service executable never makes a WAN callback a controller" {
  let single = layout("single", Native, "eth0", "eth1").unwrap()
  let exe = "/sbin/lepus"
  assert_eq(single.identify(exe, [exe, "network"]), Some(NETWORK))
  assert_eq(single.identify(exe, [exe, "bound"]), None)
  assert_eq(single.identify(exe, [exe, "network", ""]), None)
  assert_eq(single.identify(exe, [exe, "dns"]), None)
  assert_eq(
    single.identify(exe, [
      exe, "dns", "--pid-file=/run/dns.pid", "eth0", "10.42.0.1", "board", "lease",
      "eth1",
    ]),
    Some(DNS),
  )
  assert_true(layout("single", Native, "eth1", "eth1") is None)
}

///|
test "a fixture needs the right executable" {
  let family = layout("family", Fixtures, "", "").unwrap()
  let net = "/sbin/lepus-net"
  assert_eq(family.identify(net, [net, "dhcp"]), Some(DHCP))
  assert_eq(family.identify(net, [net, "manager"]), None)
  assert_eq(family.identify(net, ["/sbin/lepus", "dhcp"]), None)
}

///|
test "HTTPS and manager share one executable with distinct complete commands" {
  for
    (name, exe) in [
      ("separate", "/sbin/lepus-manager"),
      ("family", "/sbin/lepus-system"),
      ("single", "/sbin/lepus"),
    ] {
    for suffix in ["", "-init"] {
      let plan = layout(
        name + suffix,
        if suffix == "" {
          Fixtures
        } else {
          Direct
        },
        "",
        "",
      ).unwrap()
      assert_eq(plan.identify(exe, [exe, "manager"]), Some(MANAGER))
      assert_eq(plan.identify(exe, [exe, "https", "10.42.0.1"]), Some(HTTPS))
      assert_eq(plan.identify(exe, [exe, "https"]), None)
      assert_eq(plan.identify(exe, [exe, "https", "0.0.0.0"]), None)
      assert_eq(plan.identify(exe, [exe, "https", "10.42.0.1", ""]), None)
      let wrong = "/sbin/lepus-https"
      assert_eq(plan.identify(wrong, [wrong, "https", "10.42.0.1"]), None)
    }
  }
}
