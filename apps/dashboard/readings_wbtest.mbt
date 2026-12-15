///|
fn network_fixture() -> @model.NetworkSample {
  let port : @model.PortStatus = { address: "192.0.2.2/24", rx: "1", tx: "2", }
  let net : @model.NetworkSample = {
    controller: Some(Current),
    storage: None,
    wired_request: None,
    wireless_subnet: None,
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
    settings: @model.Settings::initial(),
    deadline: 0,
    trial_id: None,
  }
  net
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
