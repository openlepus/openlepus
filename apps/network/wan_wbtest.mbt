///|
fn test_lease(
  address~ : String = "192.0.2.40",
  prefix~ : Int32 = 24,
  gateway~ : String = "192.0.2.1",
  resolver~ : String = "203.0.113.53",
  alternate~ : String? = Some("203.0.113.54"),
  expires_at~ : UInt64? = Some(70UL),
  ntp~ : String? = None,
) -> LeaseEvent {
  Ack({ address, prefix, }, gateway~, resolver~, alternate~, expires_at~, ntp~)
}

///|
test "option 42 survives quiet ticks and is revoked with its lease" {
  let settings = { ..@model.Settings::initial(), wan_mode: Dhcp, }
  let event = Some(test_lease(ntp=Some("192.0.2.123")))
  let (bound, _, _) = lease_transition(
    settings,
    settings.initial_uplink(),
    event,
    11UL,
    None,
  )
  let servers = lease_ntp(event, bound, None)
  assert_eq(servers, Some("192.0.2.123"))
  let (quiet, _, _) = lease_transition(settings, bound, None, 12UL, None)
  assert_eq(lease_ntp(None, quiet, servers), servers)
  let (expired, _, _) = lease_transition(settings, bound, None, 71UL, None)
  assert_eq(lease_ntp(None, expired, servers), None)
  assert_eq(lease_ntp(Some(test_lease()), quiet, servers), None)
}

///|
test "renewal, replacement and expiry select one complete WAN record" {
  let settings = { ..@model.Settings::initial(), wan_mode: Dhcp, }
  let waiting = settings.initial_uplink()
  let (first, backup, retry) = lease_transition(
    settings,
    waiting,
    Some(test_lease()),
    11UL,
    None,
  )
  assert_false(retry)
  assert_eq(backup, Some("203.0.113.54"))
  let (renewed, _, _) = lease_transition(
    settings,
    first,
    Some(test_lease(expires_at=Some(100UL))),
    41UL,
    None,
  )
  assert_eq(renewed, { ..first, expires_at: Some(100UL), })
  assert_eq(
    lease_transition(settings, renewed, None, 99UL, None, previous=backup),
    (renewed, backup, false),
  )
  assert_eq(
    lease_transition(settings, renewed, None, 100UL, None, previous=backup),
    (renewed.lost(), None, true),
  )
  let replacement = test_lease(
    address="198.51.100.60",
    prefix=25,
    gateway="198.51.100.1",
    resolver="203.0.113.54",
    alternate=None,
    expires_at=Some(132UL),
  )
  let (second, _, _) = lease_transition(
    settings,
    renewed,
    Some(replacement),
    73UL,
    None,
  )
  assert_eq(second.address, Some({ address: "198.51.100.60", prefix: 25, }))
  assert_eq(second.gateway, Some("198.51.100.1"))
  assert_eq(
    lease_transition(settings, second, Some(Invalid), 81UL, None),
    (second.lost(), None, true),
  )
  for
    bad in [
      test_lease(address="10.42.0.7"),
      test_lease(gateway="198.51.100.1"),
      test_lease(resolver="10.42.0.8"),
      test_lease(expires_at=Some(80UL)),
    ] {
    assert_eq(
      lease_transition(settings, second, Some(bad), 81UL, None),
      (second.lost(), None, true),
    )
  }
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
  let rule = "iifname \"eth1\" udp sport 67 udp dport 68 accept"
  assert_true(wired.rules(leased).contains(rule))
  assert_false(wired.rules(fixed).contains(rule))
}

///|
test "an unusable lease requires bounded rediscovery" {
  let settings = { ..@model.Settings::initial(), wan_mode: Dhcp, }
  let waiting = settings.initial_uplink()
  let retry = Discovery::ready()
  let mut now = 100L
  for delay in [2000L, 4000L, 8000L, 16000L, 32000L, 60000L, 60000L] {
    assert_eq(
      lease_transition(settings, waiting, Some(Invalid), 2UL, None),
      (waiting, None, true),
    )
    retry.backoff(now)
    assert_eq(retry.retry_at, now + delay)
    now = retry.retry_at
  }
}

///|
test "one ACK replaces both DNS choices even with identical public link and deadline" {
  let settings = { ..@model.Settings::initial(), wan_mode: Dhcp, }
  let radio : @model.IPv4Interface = { address: "10.43.0.1", prefix: 24, }
  fn apply(
    current : @model.Uplink,
    previous : String?,
    alternate : String?,
  ) -> (@model.Uplink, String?, Bool) {
    lease_transition(
      settings,
      current,
      Some(test_lease(alternate~)),
      12UL,
      Some(radio),
      previous~,
    )
  }
  let (first, old, restart) = apply(
    settings.initial_uplink(),
    None,
    Some("203.0.113.54"),
  )
  assert_false(restart)
  let replacement = Some("203.0.113.55")
  assert_eq(apply(first, old, replacement), (first, replacement, false))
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
      "203.0.113.53", "10.43.0.7", "10.42.0.1", "192.0.2.40", "192.0.2.255", "127.0.0.1",
      "224.0.0.1", "not-an-address",
    ] {
    assert_eq(apply(first, old, Some(bad)), (first, None, false))
  }
  assert_eq(
    lease_transition(
      settings,
      first,
      Some(test_lease(resolver="10.42.0.1")),
      12UL,
      Some(radio),
      previous=old,
    ),
    (first.lost(), None, true),
  )
  assert_eq(apply(first.lost(), None, old), (first, old, false))
}
