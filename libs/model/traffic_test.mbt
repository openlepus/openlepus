///|
test "WAN uses the observation clock, preserves counter precision and reports real zero" {
  let port : @model.PortStatus = {
    address: "192.0.2.2/24",
    rx: "9007199254740993",
    tx: "0",
  }
  let first = port.counters(ifindex=3, at_ms=1000UL).unwrap()
  let next = { ..first, at_ms: 2500UL, rx: first.rx + 1500000UL, tx: 3UL, }
  let rate = next.since(first, max_ms=2000UL).unwrap()
  assert_eq(rate.at_ms, 2500UL)
  assert_eq(rate.interval_ms, 1500UL)
  assert_eq(rate.download_bps, 8000000.0)
  assert_eq(rate.upload_bps, 16.0)
  let idle = { ..next, at_ms: 3500UL, }.since(next, max_ms=2000UL).unwrap()
  assert_eq(idle.download_bps, 0.0)
  assert_eq(idle.upload_bps, 0.0)
  assert_eq(@json.from_json(@json.ToJson::to_json(rate)), rate)
}

///|
test "a malformed rate invalidates the whole network observation" {
  let rate : @model.WanRate = {
    at_ms: 2000UL,
    interval_ms: 1000UL,
    download_bps: 0.0,
    upload_bps: 100.0,
  }
  let port : Json = { "address": "10.42.0.1/24", "rx": "10", "tx": "15" }
  let frame = fn(observation : @model.WanRate) {
    let message : Json = {
      "type": "update",
      "revision": "1",
      "data": {
        "network.status": {
          "trial": false,
          "wan": port,
          "lan": port,
          "online": true,
          "leases": [],
          "settings": @json.ToJson::to_json(@model.Settings::initial()),
          "deadline": 0,
          "traffic": @json.ToJson::to_json(observation),
        },
      },
    }
    message.stringify()
  }
  ignore(@model.decode_frame(frame(rate)))
  for
    bad in [
      { ..rate, interval_ms: 0UL, },
      { ..rate, interval_ms: 2001UL, },
      { ..rate, download_bps: -1.0, },
      { ..rate, upload_bps: -1.0, },
    ] {
    reject_frame(frame(bad))
  }
}

///|
test "WAN resets, missing data, interface changes and clock gaps are not idle" {
  let bad : @model.PortStatus = { address: "192.0.2.2/24", rx: "1_0", tx: "1", }
  assert_eq(bad.counters(ifindex=1, at_ms=1UL), None)
  let first : @model.WanCounters = {
    ifindex: 2,
    at_ms: 1000UL,
    rx: 40UL,
    tx: 42UL,
  }
  let next = { ..first, at_ms: 2000UL, }
  for
    changed in [
      first,
      { ..next, at_ms: 100UL, },
      { ..next, at_ms: 3001UL, },
      { ..next, ifindex: 3, },
      { ..next, rx: 0UL, },
      { ..next, tx: 41UL, },
    ] {
    assert_eq(changed.since(first, max_ms=2000UL), None)
  }
}
