///|
test "native DHCP grant validates a complete plan and preserves infinite leases" {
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
  let grant : @dhcp.ClientGrant = {
    reply,
    address: reply.address,
    deadlines: {
      renew_at: Some(30000UL),
      rebind_at: Some(50000UL),
      expires_at: Some(60000UL),
    },
  }
  let settings = { ..@model.Settings::initial(), wan_mode: Dhcp, }
  let waiting = settings.initial_uplink()
  let event = native_lease_event(grant)
  let (bound, alternate, retry) = lease_transition(
    settings,
    waiting,
    Some(event),
    1UL,
    None,
  )
  assert_false(retry)
  assert_eq(bound.address, Some({ address: "192.0.2.40", prefix: 24, }))
  assert_eq(bound.gateway, Some("192.0.2.1"))
  assert_eq(bound.resolver, Some("203.0.113.53"))
  assert_eq(alternate, Some("203.0.113.54"))
  assert_eq(bound.expires_at, Some(60UL))
  assert_eq(lease_ntp(Some(event), bound, None), Some("192.0.2.123"))
  let infinite = {
    ..grant,
    deadlines: { renew_at: None, rebind_at: None, expires_at: None, },
  }
  let (forever, _, _) = lease_transition(
    settings,
    waiting,
    Some(native_lease_event(infinite)),
    1UL,
    None,
  )
  assert_eq(forever.expires_at, None)
  assert_eq(forever.at(0xffffffffUL).state, Bound)
  let invalid = { ..grant, reply: { ..reply, mask: Some(0xff00ff00U), }, }
  assert_true(native_lease_event(invalid) is Invalid)
  let overlap = {
    ..grant,
    address: 0x0a2a0002U,
    reply: { ..reply, routers: Some([0x0a2a0001U]), },
  }
  let (_, _, rejected) = lease_transition(
    settings,
    waiting,
    Some(native_lease_event(overlap)),
    1UL,
    None,
  )
  assert_true(rejected)
}
