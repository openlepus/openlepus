///|
test "the reap observer distinguishes a missing path from a present one" {
  assert_eq(access(b"/dev/null/child\x00", 0), 20) // ENOTDIR
  assert_eq(access(b"\x00", 0), 2) // ENOENT
  assert_eq(access(b"/dev/null\x00", 0), 0)
}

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
  assert_true(
    Native.command(b"restart", supervised=true) is Some(Interrupt(MANAGER)),
  )
  assert_true(Native.command(b"wired-path", supervised=true) is Some(WiredPath))
  assert_true(Native.command(b"reboot", supervised=true) is Some(Reboot))
  assert_true(Fixtures.command(b"restart") is Some(Interrupt(MANAGER)))
}

///|
test "real profiles can only observe and interrupt their own workers" {
  for name in ["native", "dhcp", "dns"] {
    let plan = profile(b"single", Some(name)).unwrap()
    assert_true(plan.command(b"snapshot") is Some(Snapshot(false)))
    assert_true(plan.command(b"kill-ntp") is Some(Interrupt(NTP)))
    assert_eq(
      plan.command(b"kill-dhcp") is Some(Interrupt(DHCP)),
      name != "dns",
    )
    assert_eq(plan.command(b"kill-dns") is Some(Interrupt(DNS)), name != "dhcp")
    assert_eq(
      plan.command(b"duplicate-owner") is Some(Duplicate),
      name == "native",
    )
    for cmd in [b"pause-dns", b"brief-dns"] {
      assert_eq(plan.command(cmd) is Some(Interrupt(DNS)), name == "native")
    }
    assert_eq(
      plan.command(b"kill-owner") is Some(Interrupt(NETWORK)),
      name == "native",
    )
    assert_eq(
      plan.command(b"kill-httpd") is Some(Interrupt(HTTPS)),
      name == "native",
    )
    for
      line in [
        b"restart", b"reboot", b"disable-dhcp", b"snapshot-disabled", b"kill-dns\x00",
        b"wan-status", b"wired-path", b"trial", b"disable-forwarding",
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
  assert_eq(single.identify(exe, [exe, "dnsd"]), None)
  assert_true(layout("single", Native, "eth1", "eth1") is None)
}

///|
test "each LAN command on the shared inode requires its own applet and arguments" {
  let single = layout("single", Native, "eth0", "eth1").unwrap()
  let exe = "/sbin/lepus"
  let lan = "10.42.0.1"
  let http = [lan]
  let dns = ["--pid-file=/run/dns.pid", "eth0", lan, "board", "lease", "eth1"]
  let dhcp = [
    "--pid-file=/run/dhcp.pid", "eth0", lan, "255.255.255.0", "10.42.0.100", "10.42.0.150",
  ]
  for
    (role, arg, fields) in [
      (DHCP, "dhcpd", dhcp),
      (DNS, "dnsd", dns),
      (HTTPS, "httpd", http),
      (NTP, "ntpd", ["--pid-file=/run/ntp.pid", lan, "-"]),
    ] {
    for command in ["dhcpd", "dnsd", "httpd", "ntpd", "dhcp", "dns", "https"] {
      assert_eq(
        single.identify(exe, [exe, command] + fields),
        if command == arg {
          Some(role)
        } else {
          None
        },
      )
    }
  }
}

///|
test "a fixture needs the right executable" {
  let family = layout("family", Fixtures, "", "").unwrap()
  let net = "/sbin/lepus-net"
  assert_eq(family.identify(net, [net, "dhcpd"]), Some(DHCP))
  assert_eq(family.identify(net, [net, "manager"]), None)
  assert_eq(family.identify(net, ["/sbin/lepus", "dhcpd"]), None)
  let separate = layout("separate", Fixtures, "", "").unwrap()
  for (role, arg) in [(DHCP, "dhcpd"), (DNS, "dnsd")] {
    let path = "/sbin/lepus-" + arg
    assert_eq(separate.identify(path, [path, arg]), Some(role))
    assert_eq(separate.identify(net, [net, arg]), None)
  }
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
      assert_eq(plan.identify(exe, [exe, "httpd", "10.42.0.1"]), Some(HTTPS))
      assert_eq(plan.identify(exe, [exe, "httpd"]), None)
      assert_eq(plan.identify(exe, [exe, "httpd", "0.0.0.0"]), None)
      assert_eq(plan.identify(exe, [exe, "httpd", "10.42.0.1", ""]), None)
      let wrong = "/sbin/lepus-httpd"
      assert_eq(plan.identify(wrong, [wrong, "httpd", "10.42.0.1"]), None)
    }
  }
}
