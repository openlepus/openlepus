///|
fn network_fixture() -> @model.NetworkSample {
  let port : @model.PortStatus = { address: "192.0.2.2/24", rx: "1", tx: "2", }
  let net : @model.NetworkSample = {
    controller: Some(Current),
    storage: None,
    wired_request: None,
    setup_lan: None,
    wireless_subnet: None,
    tf_operations: None,
    tf_build: None,
    boot_session: None,
    uplink: None,
    wireless_request: None,
    health: None,
    wireless: None,
    release: None,
    slot: None,
    trial: false,
    wan: port,
    lan: port,
    traffic: None,
    online: true,
    evidence: None,
    leases: [],
    dhcp: None,
    dns: None,
    settings: @model.Settings::initial(),
    deadline: 0,
    trial_id: None,
  }
  net
}

///|
test "diagnostics use the probe, service and snapshot clocks independently" {
  let initial = network_fixture()
  let net = {
    ..initial,
    evidence: Some({
      sampled_at: 50UL,
      gateway_ping: Some({
        target: initial.settings.gateway,
        result: NoReply,
        at: 48UL,
      }),
      internet: Unverified,
      radio: None,
      wired_dhcp_epoch: None,
    }),
    storage: Some({ wired: SyncPending, wireless: Ready, }),
    health: Some([
      { service: Forwarding, condition: Ready, at: Some(30UL), repairs: 0UL, },
      {
        service: LanDhcpDns,
        condition: TimedOut,
        at: Some(49UL),
        repairs: 1UL,
      },
      { service: AccessPoint, condition: Ready, at: Some(51UL), repairs: 0UL, },
    ]),
  }
  assert_eq(diagnose(Uplink, net, 50UL).advice, Some(CheckConnection))
  assert_eq(diagnose(Uplink, net, 54UL).age, Stale(6UL))
  assert_eq(diagnose(LocalDns, net, 50UL).result, DnsLocal(TimedOut))
  assert_true(diagnose(UpstreamDns, net, 50UL) == unknown_finding)
  assert_eq(diagnose(Health(Forwarding), net, 50UL).age, Fresh(20UL))
  assert_eq(diagnose(Health(Forwarding), net, 54UL).age, Stale(24UL))
  assert_true(diagnose(Health(AccessPoint), net, 53UL) == unknown_finding)
  let radio : @model.RadioObservation = {
    source: Inventory,
    state: Absent,
    at: 49UL,
    stations_known: false,
  }
  let wired = {
    ..net,
    evidence: Some({ ..net.evidence.unwrap(), radio: Some(radio), }),
  }
  assert_eq(diagnose(Health(AccessPoint), wired, 50UL).result, RadioAbsent)
  assert_true(diagnose(Health(AccessPoint), wired, 55UL) == unknown_finding)
  assert_eq(diagnose(Store(Wired), net, 51UL).age, Fresh(1UL))
  assert_eq(diagnose(Store(Wired), net, 51UL).advice, Some(CheckStorage))
  for check in @ui.diagnostics() {
    assert_true(diagnose(check, initial, 50UL) == unknown_finding)
    assert_true(
      diagnose(check, { ..net, controller: Some(Stale), }, 50UL) ==
      unknown_finding,
    )
  }
}

///|
test "the dashboard does not use the static draft or old gateway reply for a lease" {
  let base = network_fixture()
  assert_eq(gateway_view(base, 10UL).target, base.settings.gateway)
  let settings = { ..base.settings, wan_mode: Dhcp, }
  let waiting = {
    ..base,
    settings,
    evidence: Some({
      sampled_at: 10UL,
      gateway_ping: Some({ target: settings.gateway, result: Reply, at: 10UL, }),
      internet: Unverified,
      radio: None,
      wired_dhcp_epoch: None,
    }),
  }
  let pending = gateway_view(waiting, 10UL)
  assert_eq(
    (pending.state, pending.target, pending.resolver),
    (Waiting, "—", None),
  )
  let active = {
    ..waiting,
    uplink: settings.lease(
      { address: "198.51.100.60", prefix: 25, },
      gateway="198.51.100.1",
      resolver="203.0.113.54",
      expires_at=60UL,
      wireless=None,
    ),
  }
  let view = gateway_view(active, 11UL)
  assert_eq(view.state, Bound)
  assert_eq(view.target, "198.51.100.1")
  assert_eq(view.resolver, Some("203.0.113.54"))
  assert_eq(view.result, Unverified)
  let expired = gateway_view(active, 60UL)
  assert_eq(
    (expired.state, expired.target, expired.resolver),
    (Expired, "—", None),
  )
  assert_eq(uplink_view(active, 60UL).address, None)
}

///|
test "typed subscriptions isolate cards, release observers and resync after a gap" {
  let input = Readings()
  let host_ticks = Ref(0)
  let stop = input.host(_ => host_ticks.val += 1)
  let links = []
  let detach = input.network(net => net.online, value => links.push(value))
  let net = network_fixture()
  let data : @model.Values = {
    hostname: Some("test"),
    uptime_seconds: Some(1UL),
    memory: Some({ total_bytes: 100UL, available_bytes: 10UL, }),
    network: Some(net),
    maintenance: None,
  }
  input.publish(None)
  input.publish(Some(data))
  input.publish(Some(data))
  let down = { ..data, network: Some({ ..net, online: false, }), }
  input.publish(Some(down))
  assert_eq(host_ticks.val, 1)
  assert_eq(links, [true, false])
  let tick = { ..down, uptime_seconds: Some(2UL), }
  input.publish(Some(tick))
  assert_eq(host_ticks.val, 2)
  assert_eq(links, [true, false])
  input.publish(None)
  input.publish(Some(tick))
  assert_eq(host_ticks.val, 3)
  assert_eq(links, [true, false, false])
  stop()
  detach()
  input.publish(Some(data))
  assert_eq(host_ticks.val, 3)
  assert_eq(links.length(), 3)
}

///|
test "a memory-only page responds to partial selections, gaps and duplicate values" {
  let source = Readings()
  let samples = []
  let stop = source.observe(values => values.memory, value => {
    samples.push(value)
  })
  defer stop()
  let memory : @model.MemorySample = {
    total_bytes: 100UL,
    available_bytes: 80UL,
  }
  let only : @model.Values = {
    hostname: None,
    uptime_seconds: None,
    memory: Some(memory),
    network: None,
    maintenance: None,
  }
  source.publish(Some(only))
  source.publish(Some({ ..only, maintenance: Some(Receiving), }))
  source.publish(Some({ ..only, maintenance: Some(Writing(percent=20)), }))
  assert_eq(samples, [memory])
  source.publish(None)
  source.publish(Some(only))
  assert_eq(samples, [memory, memory])
}

///|
test "the latest data renders on mount, actions fail closed until a fresh snapshot" {
  let data = Readings()
  let net = {
    ..network_fixture(),
    slot: Some(System(A)),
    release: Some("v1"),
    wireless: Some({
      ssid: "radio",
      enabled: true,
      stations: [],
      deadline: 0,
      trial_id: None,
      notice: Quiet,
    }),
  }
  let initial : @model.Values = {
    hostname: None,
    memory: None,
    network: Some(net),
    uptime_seconds: Some(10UL),
    maintenance: Some(Idle),
  }
  data.publish(Some(initial))
  let states = []
  let stop = data.controls(access => access, access => states.push(access))
  defer stop()
  let ready = states[0]
  assert_true(ready.install && ready.reset && !ready.accept)
  assert_eq(ready.wired, Editable)
  assert_eq(ready.wireless, Editable)
  let disabled = @ui.actions(None)
  data.uploading.set(true)
  assert_eq(states.last(), Some(disabled))
  data.publish(Some({ ..initial, maintenance: Some(Writing(percent=25)), }))
  data.uploading.set(false)
  assert_eq(states.length(), 2)
  data.publish(None)
  data.publish(Some(initial))
  assert_eq(states.last(), Some(ready))
  data.publish(None)
  assert_eq(states.last(), Some(disabled))
  let queued = @ui.actions(
    Some({ ..initial, network: Some({ ..net, wired_request: Some(Apply), }), }),
  )
  assert_eq(queued.wired, Queued(Apply))
  assert_false(queued.install || queued.reset || queued.wired.allows(Apply))
  let trial = @ui.actions(
    Some({ ..initial, network: Some({ ..net, trial: true, }), }),
  )
  assert_true(trial.accept)
  assert_false(trial.install || trial.reset || trial.wireless.allows(Apply))
  let recovery = @ui.actions(
    Some({ ..initial, network: Some({ ..net, slot: Some(Recovery), }), }),
  )
  assert_true(recovery.install)
  assert_eq(recovery.wired, Waiting)
  assert_eq(recovery.wireless, Waiting)
}

///|
test "reservation access follows authoritative snapshots and local operation ownership" {
  let source = Readings()
  let net = network_fixture()
  let saved = {
    ..net,
    settings: {
      ..net.settings,
      reservations: [{ mac: "02:00:00:00:00:01", address: "192.0.2.5", }],
    },
  }
  let ready = { ..saved, dhcp: Some({ storage: Ready, pool: None, }), }
  fn publish(network : @model.NetworkSample) {
    source.publish(
      Some({
        network: Some(network),
        hostname: None,
        memory: None,
        uptime_seconds: Some(10UL),
        maintenance: Some(Idle),
      }),
    )
  }
  assert_true(source.reservation_access() == Locked)
  publish(net)
  assert_true(source.reservation_access() == Locked)
  publish(saved)
  assert_true(source.reservation_access() == RemoveOnly)
  publish(ready)
  assert_true(source.reservation_access() == Editable)
  source.uploading.set(true)
  assert_true(source.reservation_access() == Locked)
  source.uploading.set(false)
  publish({ ..ready, controller: Some(Stale), })
  assert_true(source.reservation_access() == Locked)
  publish({ ..ready, dhcp: Some({ storage: ReadOnly, pool: None, }), })
  assert_true(source.reservation_access() == Locked)
  source.publish(None)
  assert_true(source.reservation_access() == Locked)
  publish(ready)
  assert_true(source.reservation_access() == Editable)
}
