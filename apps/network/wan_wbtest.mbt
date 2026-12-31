///|
test "a renewal replaces deadlines and options as a unit" {
  let settings = { ..@model.Settings::initial(), wan_mode: Dhcp, }
  let grant = test_grant()
  let first = WanPlan::from_grant(settings, grant, 11000UL, None).unwrap()
  let renewed = {
    ..grant,
    deadlines: @dhcp.client_deadlines(60U, None, None, 40000UL, 41000UL).unwrap(),
  }
  let next = WanPlan::from_grant(settings, renewed, 41000UL, None).unwrap()
  assert_eq(next.link, { ..first.link, expires_at: Some(100UL), })
  assert_eq(next.ntp, first.ntp)
  assert_false(next.expired(99999UL))
  assert_true(next.expired(100000UL))
  let replacement = {
    ..renewed,
    address: 0xc633643cU,
    reply: {
      ..grant.reply,
      mask: Some(0xffffff80U),
      routers: Some([0xc6336401U]),
      resolvers: Some([0xcb007136U]),
      ntp: None,
    },
  }
  let second = WanPlan::from_grant(settings, replacement, 73000UL, None).unwrap()
  assert_eq(
    second.link.address,
    Some({ address: "198.51.100.60", prefix: 25, }),
  )
  assert_eq(second.link.gateway, Some("198.51.100.1"))
  assert_eq(second.alternate, None)
  assert_eq(second.ntp, None)
}

///|
test "the leased DNS adapter and renewal rule exist only in dynamic mode" {
  let wired = wired_ports(Some("eth1"), Some("eth0"))
  let fixed = @model.Settings::initial()
  let leased = { ..fixed, wan_mode: Dhcp, }
  let args = wired.lan_dns_args(leased)
  assert_true(args.contains("--servers-file=" + WAN_SERVERS))
  assert_false(args.any(arg => arg.has_prefix("--server=")))
  assert_true(
    wired
    .lan_dns_args(leased, role=Dhcp)
    .contains("--dhcp-option=6," + leased.lan),
  )
  assert_false(
    wired.lan_dns_args(fixed).contains("--servers-file=" + WAN_SERVERS),
  )
  for settings in [leased, fixed] {
    guard wired.rules(settings) is Router(input~, ..) else {
      fail("missing router policy")
    }
    assert_eq(
      input.contains({
        matches: [Ingress("eth1"), UdpSource(67), Udp(68)],
        decision: Accept,
      }),
      settings.wan_mode == Dhcp,
    )
  }
}

///|
test "invalid identities never open a transport and rediscovery has bounded delays" {
  for
    address in [
      "invalid", "00:00:00:00:00:00", "01:02:03:04:05:06", "ff:ff:ff:ff:ff:ff",
    ] {
    assert_true(wan_identity(address, 1U, 100UL) is None)
  }
  let (mac, machine) = wan_identity("02:00:00:00:00:AB", 1U, 100UL).unwrap()
  assert_eq(mac, b"\x02\x00\x00\x00\x00\xab")
  assert_eq(
    machine.outbound(),
    @dhcp.ClientSend(1U, @dhcp.ClientDiscover, None),
  )
  let retry = Discovery::ready()
  let mut now = 100UL
  for delay in [2000UL, 4000UL, 8000UL, 16000UL, 32000UL, 60000UL, 60000UL] {
    retry.backoff(now)
    assert_eq(retry.retry_at, now + delay)
    now = retry.retry_at
  }
}

///|
test "one ACK replaces both DNS choices even with identical public link and deadline" {
  let settings = { ..@model.Settings::initial(), wan_mode: Dhcp, }
  let radio : @model.IPv4Interface = { address: "10.43.0.1", prefix: 24, }
  let grant = test_grant()
  fn apply(alternate : UInt32) -> WanPlan {
    let reply = { ..grant.reply, resolvers: Some([0xcb007135U, alternate]), }
    WanPlan::from_grant(settings, { ..grant, reply, }, 12000UL, Some(radio)).unwrap()
  }
  let before = apply(0xcb007136U)
  let first = before.link
  let old = before.alternate
  let replacement = Some("203.0.113.55")
  let changed = apply(0xcb007137U)
  assert_eq(changed.link, first)
  assert_eq(changed.alternate, replacement)
  for option in ["combined", "split", "dhcp", "dns", "native"] {
    let lan = Listeners::new(Lan, option=Some(option))
    let before = lan.upstreams(first, old)
    let after = lan.upstreams(first, replacement)
    assert_eq(before != after, option is ("dns" | "native"))
    assert_eq(
      Listeners::new(Radio, option=Some(option)).upstreams(first, old),
      (None, None),
    )
    assert_eq(lan.upstreams({ ..first, expires_at: Some(120UL), }, old), before)
    assert_eq(lan.upstreams(first.lost(), old), (None, None))
    let fixed = @model.Settings::initial().initial_uplink()
    assert_eq(lan.upstreams(fixed, old), (fixed.resolver, None))
  }
  for
    bad in [
      0xcb007135U, 0x0a2b0007U, 0x0a2a0001U, 0xc0000228U, 0xc00002ffU, 0x7f000001U,
      0xe0000001U,
    ] {
    let filtered = apply(bad)
    assert_eq(filtered.link, first)
    assert_eq(filtered.alternate, None)
  }
}

///|
async test "carrier sampling remembers a rapid cable replacement and waits while down" {
  let root = @fs.tmpdir(prefix="openlepus-carrier")
  defer @fs.remove(root, recursive=true)
  let carrier = WanCarrier::new()
  @fs.write_text(root + "/carrier_changes", "0\n")
  @fs.write_text(root + "/carrier", "0\n")
  assert_true(carrier.changed(root, 0UL))
  assert_true(carrier.down)
  @fs.write_text(root + "/carrier_changes", "1\n")
  @fs.write_text(root + "/carrier", "1\n")
  assert_false(carrier.changed(root, 999UL))
  assert_true(carrier.changed(root, 1000UL))
  assert_false(carrier.down)
  @fs.write_text(root + "/carrier_changes", "3\n")
  assert_true(carrier.changed(root, 2000UL))
  assert_false(carrier.down)
  assert_false(carrier.changed(root, 3000UL))
  @fs.write_text(root + "/carrier_changes", "4\n")
  @fs.write_text(root + "/carrier", "0\n")
  assert_true(carrier.changed(root, 4000UL))
  assert_true(carrier.down)
}
