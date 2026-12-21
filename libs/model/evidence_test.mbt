///|
test "device observation time survives serialization and is independent of host ticks" {
  let evidence : @model.NetworkEvidence = {
    sampled_at: 100UL,
    gateway_ping: Some({ target: "192.0.2.1", at: 98UL, result: Reply, }),
    internet: Unverified,
    radio: Some({
      source: AccessPoint,
      state: Ready,
      at: 99UL,
      stations_known: false,
    }),
    wired_dhcp_epoch: Some(1700000000UL),
  }
  let port : Json = { "address": "192.0.2.2/24", "rx": "4", "tx": "2" }
  let sample : @model.NetworkSample = @json.from_json({
    "trial": false,
    "wan": port,
    "lan": port,
    "online": true,
    "leases": [],
    "evidence": @json.ToJson::to_json(evidence),
    "settings": @json.ToJson::to_json(@model.Settings::initial()),
    "deadline": 0,
  })
  assert_eq(sample.dns, None)
  let values : @model.Values = {
    hostname: None,
    uptime_seconds: Some(99UL),
    network: Some(sample),
    maintenance: None,
    memory: None,
  }
  for frame in [@model.Frame::Snapshot(1UL, values), Update(2UL, values)] {
    let encoded = frame.encode()
    assert_eq(@model.decode_frame(encoded), frame)
    assert_true(encoded.contains("\"internet\":\"Unverified\""))
    assert_true(encoded.contains("\"sampled_at\":\"100\""))
    assert_false(encoded.contains("password") || encoded.contains("pid"))
    reject_frame(encoded.replace(old="Unverified", new="Reply"))
    reject_frame(encoded.replace(old="AccessPoint", new="Inventory"))
  }
  assert_eq(evidence.gateway("192.0.2.1", 99UL), (Reply, Fresh(2UL)))
  assert_eq(evidence.gateway("192.0.2.1", 104UL), (Unverified, Stale(6UL)))
  assert_eq(evidence.gateway("192.0.2.2", 99UL), (Unverified, Unknown))
  assert_eq(evidence.freshness(100UL, 99UL), Fresh(0UL))
  assert_eq(evidence.freshness(98UL, 103UL), Fresh(5UL))
  assert_eq(evidence.freshness(98UL, 104UL), Stale(6UL))
  assert_eq(evidence.freshness(101UL, 102UL), Unknown)
  assert_eq(evidence.freshness(0UL, 4294967296UL), Stale(4294967296UL))
}

///|
test "DNS observations expose only aggregate counters and independent check times" {
  let public : Json = {
    "at": "45",
    "readiness": "Ready",
    "local_only": false,
    "has_resolver": true,
    "upstream": "Refused",
    "upstream_at": "41",
    "queries": "18446744073709551615",
    "cache_hits": "3",
    "local_hits": "4",
    "capacity_rejections": "12",
    "forwarded": "5",
    "timeouts": "6",
    "servfail": "7",
    "refused": "8",
    "other_failures": "9",
    "alternate_attempts": "10",
    "alternate_successes": "0",
  }
  let observation : @model.DnsObservation = @json.from_json(public)
  assert_eq(@json.ToJson::to_json(observation), public)
  assert_eq(observation.queries, 18446744073709551615UL)
  assert_eq(observation.capacity_rejections, Some(12UL))
  for count in [None, Some(0UL)] {
    let sample = { ..observation, capacity_rejections: count, }
    let wire = @json.ToJson::to_json(sample)
    assert_eq(
      wire.stringify().contains("\"capacity_rejections\""),
      count is Some(_),
    )
    assert_eq(@json.from_json(wire), sample)
  }
  assert_eq(observation.upstream, Some(Refused))
  let unknown : @model.DnsStatus = @json.from_json({})
  assert_eq(unknown, { wired: None, wireless: None, })
  for
    upstream in [
      Some(@model.UpstreamResult::Answer),
      Some(Timeout),
      Some(Servfail),
      Some(Refused),
      Some(OtherFailure),
      None,
    ] {
    let status = { ..unknown, wired: Some({ ..observation, upstream, }), }
    assert_eq(@json.from_json(@json.ToJson::to_json(status)), status)
  }
}

///|
test "a retained lease has a lifetime, never a connectivity result" {
  let lease : @model.Lease = {
    name: "wired",
    address: "10.42.0.100",
    mac: "02:00:00:00:00:ab",
    expires: "1700000001",
  }
  assert_eq(lease.lifetime(None), Unknown)
  assert_eq(lease.lifetime(Some(1700000000UL)), Remaining(1UL))
  assert_eq(lease.lifetime(Some(1700000001UL)), Expired)
  assert_eq(lease.lifetime(Some(1700000002UL)), Expired)
  assert_eq({ ..lease, expires: "0", }.lifetime(Some(100UL)), Unlimited)
  for expires in ["", "-1", "x", "0_0", "18446744073709551616"] {
    assert_eq({ ..lease, expires, }.lifetime(Some(100UL)), Unknown)
  }
  assert_eq(@model.mac_address("02:00:00:00:00:AB"), Some(lease.mac))
  for mac in ["x2:00:00:00:00:aa", "0:000:00:00:00:aa", "", "02::00:00:00:ab"] {
    assert_eq(@model.mac_address(mac), None)
  }
}

///|
test "wireless inventory, AP and station results stay distinguishable" {
  for
    (source, state, stations_known) in [
      (@model.RadioSource::Inventory, @model.RadioState::Absent, false),
      (Inventory, Unknown, false),
      (AccessPoint, Disabled, false),
      (AccessPoint, Unknown, false),
      (AccessPoint, Unready, false),
      (AccessPoint, Ready, false),
      (AccessPoint, Ready, true),
    ] {
    let radio : @model.RadioObservation = {
      source,
      state,
      at: 7UL,
      stations_known,
    }
    let encoded = @json.ToJson::to_json(radio)
    assert_eq(@json.from_json(encoded), radio)
  }
}
