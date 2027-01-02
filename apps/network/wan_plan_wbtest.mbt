///|
fn test_grant() -> @dhcp.ClientGrant {
  let reply : @dhcp.ClientReply = {
    kind: Ack,
    xid: 1U,
    chaddr: b"\x02\x00\x00\x00\x00\x07",
    client_id: None,
    server_id: 0xc0000201U,
    address: 0xc0000228U,
    mask: Some(0xffffff00U),
    routers: Some([0xc0000201U]),
    resolvers: Some([0xcb007135U, 0xcb007136U]),
    ntp: Some([0xc000027bU]),
    lease_seconds: Some(60U),
    renewal_seconds: None,
    rebinding_seconds: None,
  }
  {
    reply,
    address: reply.address,
    deadlines: {
      renew_at: Some(30000UL),
      rebind_at: Some(50000UL),
      expires_at: Some(60000UL),
    },
  }
}

///|
test "the installed plan outlives a session and expires on the client's exact deadline" {
  let settings = { ..@model.Settings::initial(), wan_mode: Dhcp, }
  let original = test_grant()
  let grant = {
    ..original,
    deadlines: @dhcp.client_deadlines(60U, None, None, 990UL, 1000UL).unwrap(),
  }
  let plan = WanPlan::from_grant(settings, grant, 1000UL, None).unwrap()
  let client : WanClient = {
    carrier: WanCarrier::new(),
    ports: wired_ports(Some("eth1"), Some("eth0")),
    session: None,
    plan,
    discovery: Discovery::ready(),
    dirty: false,
  }
  client.stop()
  assert_eq(client.plan.link.expires_at, Some(61UL))
  assert_eq(client.plan.link.at(60UL).state, Bound)
  assert_eq(client.plan.link.at(61UL).state, Expired)
  for now in [60000UL, 60989UL, 60990UL, 60991UL] {
    assert_eq(client.plan.expired(now), now >= 60990UL)
    assert_eq(
      WanPlan::from_grant(settings, grant, now, None) is None,
      now >= 60990UL,
    )
  }
  assert_eq(client.plan.lost().link, plan.link.lost())
  assert_eq(client.plan.lost().alternate, None)
  assert_eq(client.plan.lost().ntp, None)
  assert_eq(client.plan.lost().deadlines, None)
}

///|
test "native DHCP grant validates a complete plan and preserves infinite leases" {
  let settings = { ..@model.Settings::initial(), wan_mode: Dhcp, }
  let grant = test_grant()
  let reply = grant.reply
  let plan = WanPlan::from_grant(settings, grant, 1UL, None).unwrap()
  assert_eq(plan.link.address, Some({ address: "192.0.2.40", prefix: 24, }))
  assert_eq(plan.link.gateway, Some("192.0.2.1"))
  assert_eq(plan.link.resolver, Some("203.0.113.53"))
  assert_eq(plan.alternate, Some("203.0.113.54"))
  assert_eq(plan.link.expires_at, Some(60UL))
  assert_eq(plan.ntp, Some(["192.0.2.123"]))
  let infinite = {
    ..grant,
    deadlines: { renew_at: None, rebind_at: None, expires_at: None, },
  }
  let forever = WanPlan::from_grant(settings, infinite, 1UL, None).unwrap()
  assert_eq(forever.link.expires_at, None)
  assert_false(forever.expired(0xffffffffffffffffUL))
  for
    invalid in [
      { ..reply, mask: Some(0xff00ff00U), },
      { ..reply, routers: Some([0xc6336401U]), },
      { ..reply, resolvers: Some([0x0a2a0008U]), },
      { ..reply, resolvers: None, },
      { ..reply, routers: Some([]), },
    ] {
    assert_true(
      WanPlan::from_grant(settings, { ..grant, reply: invalid, }, 1UL, None)
      is None,
    )
  }
  let overlap = {
    ..grant,
    address: 0x0a2a0002U,
    reply: { ..reply, routers: Some([0x0a2a0001U]), },
  }
  assert_true(WanPlan::from_grant(settings, overlap, 1UL, None) is None)
}

///|
async test "a repeated grant needs live gateway evidence before extending the lease" {
  let settings = { ..@model.Settings::initial(), wan_mode: Dhcp, }
  let grant = test_grant()
  let original = WanPlan::from_grant(settings, grant, 1000UL, None).unwrap()
  let renewed = WanPlan::from_grant(
    settings,
    {
      ..grant,
      deadlines: @dhcp.client_deadlines(60U, None, None, 31000UL, 31000UL).unwrap(),
    },
    31000UL,
    None,
  ).unwrap()
  let client : WanClient = {
    carrier: WanCarrier::new(),
    ports: wired_ports(Some("eth1"), Some("eth0"), profile=Some("native")),
    session: None,
    plan: original,
    discovery: Discovery::ready(),
    dirty: false,
  }
  let accepted = try {
    client.install(renewed, ensure_gateway=(_, _) => {
      fail("route observation unavailable")
    })
    true
  } catch {
    _ => false
  }
  assert_false(accepted)
  assert_false(client.dirty)
  assert_eq(client.plan.link, original.link)
  client.install(renewed, ensure_gateway=(ports, gateway) => {
    assert_eq(ports.wan, "eth1")
    assert_eq(gateway, "192.0.2.1")
  })
  assert_eq(client.plan.link, renewed.link)
  assert_not_eq(client.plan.link.expires_at, original.link.expires_at)
}

///|
async test "a time-only renewal leaves the installed DNS pair and WAN path alone" {
  let settings = { ..@model.Settings::initial(), wan_mode: Dhcp, }
  let grant = test_grant()
  let plan = WanPlan::from_grant(settings, grant, 1000UL, None).unwrap()
  let ports = wired_ports(Some("eth1"), Some("eth0"), profile=Some("native"))
  let client : WanClient = {
    carrier: WanCarrier::new(),
    ports,
    session: None,
    plan,
    discovery: Discovery::ready(),
    dirty: false,
  }
  let previous = ports.services.desired
  for ntp in [Some([0xc000027cU]), Some([0xc000027bU]), None] {
    let next = WanPlan::from_grant(
      settings,
      { ..grant, reply: { ..grant.reply, ntp, }, },
      1000UL,
      None,
    ).unwrap()
    client.install(next, ensure_gateway=(_, gateway) => {
      assert_eq(gateway, "192.0.2.1")
    })
    assert_eq(ports.time_sources, ntp.unwrap_or([]).map(dhcp_ipv4))
    assert_eq(ports.services.desired, previous)
    assert_eq(client.plan.link, plan.link)
    assert_false(client.dirty)
  }
}

///|
async test "a dirty or incomplete WAN grant cannot confirm a wired trial" {
  let settings = { ..@model.Settings::initial(), wan_mode: Dhcp, }
  let plan = WanPlan::from_grant(settings, test_grant(), 1UL, None).unwrap()
  let client : WanClient = {
    carrier: WanCarrier::new(),
    ports: wired_ports(Some("eth1"), Some("eth0"), profile=Some("native")),
    session: None,
    plan,
    discovery: Discovery::ready(),
    dirty: true,
  }
  assert_false(client.trial_ready(settings))
  client.dirty = false
  assert_false(client.trial_ready({ ..settings, lan: "invalid", }))
  for
    link in [
      { ..plan.link, address: None, },
      { ..plan.link, gateway: None, },
      { ..plan.link, state: Waiting, },
      { ..plan.link, state: Expired, },
    ] {
    client.plan = { ..plan, link, }
    assert_false(client.trial_ready(settings))
    assert_eq(client.plan.link, link)
  }
}
