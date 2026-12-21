///|
test "DNS results expire on the observation clock or loss of their WAN lease" {
  let sample : @model.DnsObservation = {
    at: 101UL,
    readiness: Ready,
    local_only: false,
    has_resolver: true,
    upstream: Some(Servfail),
    upstream_at: Some(99UL),
    queries: 1UL,
    cache_hits: 0UL,
    local_hits: 0UL,
    capacity_rejections: Some(0UL),
    forwarded: 0UL,
    timeouts: 0UL,
    servfail: 1UL,
    refused: 0UL,
    other_failures: 0UL,
    alternate_attempts: 0UL,
    alternate_successes: 0UL,
  }
  let clock : @model.NetworkEvidence = {
    sampled_at: 101UL,
    gateway_ping: None,
    internet: Unverified,
    radio: None,
    wired_dhcp_epoch: None,
  }
  let empty = network_fixture()
  let net = {
    ..empty,
    dns: Some({ wired: Some(sample), wireless: None, }),
    evidence: Some(clock),
  }
  assert_true(dns_view(empty, 100UL, Wired) == Absent)
  assert_true(dns_view(net, 100UL, Wireless) == Absent)
  assert_true(
    dns_view(net, 104UL, Wired) == Measured(sample, DnsUpstream(Some(Servfail))),
  )
  assert_true(
    dns_view(net, 105UL, Wired) == Measured(sample, DnsUpstream(None)),
  )
  assert_true(dns_view(net, 107UL, Wired) == Expired(6UL))
  assert_eq(diagnose(LocalDns, net, 105UL).age, Fresh(4UL))
  assert_eq(diagnose(UpstreamDns, net, 104UL).advice, Some(CheckResolver))
  assert_eq(diagnose(UpstreamDns, net, 105UL).age, Stale(6UL))
  assert_eq(diagnose(UpstreamDns, net, 105UL).advice, None)
  let settings = { ..net.settings, wan_mode: Dhcp, }
  let lease = settings
    .lease(
      settings.port(Wan),
      gateway=settings.gateway,
      resolver=settings.resolver,
      expires_at=102UL,
      wireless=None,
    )
    .unwrap()
  let leased = { ..net, settings, uplink: Some(lease), }
  assert_true(
    dns_view(leased, 101UL, Wired) ==
    Measured(sample, DnsUpstream(Some(Servfail))),
  )
  assert_true(dns_view(leased, 102UL, Wired) == Measured(sample, DnsNoResolver))
  assert_eq(diagnose(UpstreamDns, leased, 102UL).result, DnsNoResolver)
  let waiting = { ..leased, uplink: Some(settings.initial_uplink()), }
  assert_true(
    dns_view(waiting, 101UL, Wired) == Measured(sample, DnsNoResolver),
  )
  assert_true(
    dns_view({ ..net, controller: None, }, 100UL, Wired) == Unavailable,
  )
  assert_true(dns_view({ ..net, evidence: None, }, 100UL, Wired) == Unavailable)
  let before = { ..clock, sampled_at: 100UL, }
  assert_true(
    dns_view({ ..net, evidence: Some(before), }, 101UL, Wired) == Unavailable,
  )
  for upstream_at in [None, Some(102UL)] {
    let future = { ..sample, upstream_at, }
    let unknown = {
      ..net,
      dns: Some({ wired: Some(future), wireless: None, }),
    }
    assert_true(
      dns_view(unknown, 102UL, Wired) == Measured(future, DnsUpstream(None)),
    )
  }
}
