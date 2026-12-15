///|
test "legacy static plans remain readable while the selection persists independently of the lease" {
  let previous =
    #|{"wan":"192.0.2.2","wan_prefix":24,"gateway":"192.0.2.1","resolver":"203.0.113.53","lan":"10.42.0.1","lan_prefix":24,"first":"10.42.0.100","last":"10.42.0.150","allow_http":true}
  let fixed = @model.Settings::decode(previous)
  assert_eq(fixed, { ..@model.Settings::initial(), resolver: "203.0.113.53", })
  let static_link = fixed.initial_uplink()
  assert_eq(static_link.state, Static)
  assert_eq(static_link.at(100UL), static_link)
  assert_eq(static_link.address, Some(fixed.port(Wan)))
  assert_eq(static_link.gateway, Some(fixed.gateway))
  assert_eq(static_link.resolver, Some(fixed.resolver))
  let dynamic = { ..fixed, wan_mode: Dhcp, }
  assert_eq(@model.Settings::decode(dynamic.encode()), dynamic)
  let waiting = dynamic.initial_uplink()
  assert_eq(@json.to_json(waiting), { "state": "Waiting" })
  assert_eq(waiting.at(100UL), waiting)
  assert_true(dynamic.encode().contains("\"wan_mode\":\"Dhcp\""))
  for mode in ["", "Static ", "dhcp", "unknown"] {
    try
      @model.Settings::decode(dynamic.encode().replace(old="Dhcp", new=mode))
    catch {
      _ => ()
    } noraise {
      _ => fail("invalid WAN mode")
    }
  }
  try
    @model.Settings::decode(previous.replace(old="}", new=",\"other\":true}"))
  catch {
    _ => ()
  } noraise {
    _ => fail("unknown field accepted")
  }
}

///|
test "DHCP masks must be canonical contiguous masks with two usable hosts" {
  let ip = "198.51.100.130"
  let expected : @model.IPv4Interface = { address: ip, prefix: 25, }
  assert_eq(
    @model.IPv4Interface::from_mask(ip, "255.255.255.128"),
    Some(expected),
  )
  for
    bad in [
      "", "24", "255.255.255.00", "255.255.255.256", "255.0.255.0", "255.255.255.1",
      "255.255.255.254", "255.255.255.255", "0.0.0.0",
    ] {
    assert_eq(@model.IPv4Interface::from_mask(ip, bad), None)
  }
  assert_eq(
    @model.IPv4Interface::from_mask("198.51.100.128", "255.255.255.128"),
    None,
  )
}

///|
test "a dormant static subnet cannot block DHCP but an overlapping lease is never installed" {
  let s = @model.Settings::initial()
  let dynamic = {
    ..s,
    wan_mode: Dhcp,
    lan: "192.0.2.1",
    first: "192.0.2.20",
    last: "192.0.2.29",
  }
  let radio : @model.IPv4Interface = { address: "10.43.0.1", prefix: 24, }
  assert_eq(dynamic.problem(wireless=Some(radio)), None)
  assert_eq({ ..dynamic, wan_mode: Static, }.problem(), Some(NetworkOverlap))
  let address : @model.IPv4Interface = { address: "198.51.100.60", prefix: 25, }
  let gateway = "198.51.100.1"
  let resolver = "203.0.113.54"
  for
    (ip, gw, dns) in [
      (dynamic.port(Lan), "192.0.2.254", resolver),
      (radio, "10.43.0.2", resolver),
      (address, "198.51.100.129", resolver),
      (address, gateway, radio.address),
      (address, gateway, dynamic.lan),
      (address, gateway, address.address),
    ] {
    assert_eq(
      dynamic.lease(
        ip,
        gateway=gw,
        resolver=dns,
        expires_at=120UL,
        wireless=Some(radio),
      ),
      None,
    )
  }
  assert_eq(
    s.lease(address, gateway~, resolver~, expires_at=120UL, wireless=None),
    None,
  )
  guard dynamic.lease(
      address,
      gateway~,
      resolver~,
      expires_at=120UL,
      wireless=Some(radio),
    )
    is Some(lease) else {
    fail("valid DHCP lease rejected")
  }
  assert_eq(lease.state, Bound)
  assert_eq(lease.at(119UL), lease)
  assert_eq(@json.to_json(lease.at(120UL)), { "state": "Expired" })
  assert_eq(lease.at(121UL), lease.lost())
  assert_eq(@json.from_json(@json.to_json(lease)), lease)
  assert_false(dynamic.encode().contains(resolver))
}
