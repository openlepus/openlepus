///|
async test "old, missing or malformed gateway records cannot endorse a new route" {
  let root = @fs.tmpdir(prefix="gateway-evidence")
  defer @fs.remove(root, recursive=true)
  let writer = State(root)
  let reader = State(root)
  let ping : @model.GatewayPing = {
    target: "192.0.2.1",
    result: Reply,
    at: 50UL,
  }
  assert_eq(reader.gateway(ping.target), None)
  for result in [@model.Reachability::Reply, NoReply, Unverified] {
    let current = { ..ping, result, }
    writer.publish(Gateway(current))
    assert_eq(reader.gateway("192.0.2.3"), None)
    assert_eq(State(root).gateway(ping.target), Some(current))
  }
  for invalid in ["up", "down", "{", "{}"] {
    @fs.write_text(writer.path(Link), invalid)
    assert_eq(reader.gateway(ping.target), None)
  }
}

///|
async test "empty, unreadable and retained wired lease tables have different evidence" {
  let root = @fs.tmpdir(prefix="lease-evidence")
  defer @fs.remove(root, recursive=true)
  let state = State(root)
  assert_eq(state.lease_table(), ([], None, None))
  let path = state.path(Leases)
  @fs.write_text(path, "")
  assert_true(state.lease_table() is ([], Some(_), None))
  @fs.write_text(path, "incomplete\n")
  assert_eq(state.lease_table(), ([], None, None))
  let rows =
    #|1 02:00:00:00:00:AB 10.42.0.100 * *
    #|1 02:00:00:00:00:ab 10.42.0.100 retained *
    #|0 02:00:00:00:00:ab 10.42.0.101 * *
    #|oops 02:00:00:00:00:cd 10.42.0.102 other *
  @fs.write_text(path, rows)
  let (leases, epoch, _) = state.lease_table()
  assert_eq(leases.length(), 3)
  assert_eq(leases[0].mac, "02:00:00:00:00:ab")
  assert_eq(leases[0].name, "retained")
  assert_eq(leases[0].lifetime(epoch), Expired)
  assert_eq(leases[1].name, "")
  assert_eq(leases[1].lifetime(epoch), Unlimited)
  assert_eq(leases[2].lifetime(epoch), Unknown)
  @fs.write_text(
    path, "100 02:00:00:00:00:ab 10.42.0.100 peer 0102 70656572 99\n#declined 10.42.0.101 600\n#held 10.42.0.102 900\n",
  )
  let (active, now, _) = state.lease_table(now=98UL)
  assert_true(now is Some(_))
  assert_eq(active, [
    {
      expires: (now.unwrap() + 1UL).to_string(),
      mac: "02:00:00:00:00:ab",
      address: "10.42.0.100",
      name: "peer",
    },
  ])
}

///|
test "management admission includes old addresses and quarantines through the final second" {
  let plan = @model.Settings::initial()
  for
    line in [
      "#declined 10.42.0.1 600", "#held 10.42.0.1 600", "1 02:00:00:00:00:ab 10.42.0.1 peer 0102 70656572 600",
    ] {
    assert_true(conflicts(plan, [line], 599UL, 1000UL))
    assert_true(conflicts(plan, [line], 600UL, 1000UL))
    assert_false(conflicts(plan, [line], 601UL, 0UL))
    assert_false(conflicts({ ..plan, lan: "10.42.0.2", }, [line], 599UL, 0UL))
  }
  let lease = ["100 02:00:00:00:00:ab 10.42.0.1 peer *"]
  assert_true(conflicts(plan, lease, 601UL, 99UL))
  assert_false(conflicts(plan, lease, 601UL, 101UL))
  for
    line in [
      "#held 10.42.0.1", "#held 10.42.0.1 broken", "#held 10.42.0.1 600 extra extra extra 0",
    ] {
    try conflicts(plan, [line], 1UL, 1UL) catch {
      _ => ()
    } noraise {
      _ => fail("admitted an incomplete address hold")
    }
  }
}

///|
async test "absent hardware and failed inventory do not fabricate an editor" {
  let root = @fs.tmpdir(prefix="radio-evidence")
  defer @fs.remove(root, recursive=true)
  @fs.mkdir(root + "/wifi")
  let writer = State(root)
  for state in [@model.RadioState::Absent, Unknown] {
    let observation : @model.RadioObservation = {
      source: Inventory,
      at: 24UL,
      state,
      stations_known: false,
    }
    writer.publish(Wireless(None, observation))
    let record = State(root).radio()
    assert_eq(record.status, None)
    assert_eq(record.observation, observation)
  }
}

///|
test "a station list expires independently of settings and a pending trial" {
  let status : @model.WirelessStatus = {
    enabled: true,
    ssid: "lab",
    stations: ["02:00:00:00:00:ab"],
    deadline: 55,
    trial_id: Some("pending"),
    notice: Quiet,
  }
  let observation : @model.RadioObservation = {
    source: AccessPoint,
    at: 40UL,
    state: Ready,
    stations_known: true,
  }
  let evidence : @model.NetworkEvidence = {
    sampled_at: 45UL,
    radio: Some(observation),
    gateway_ping: None,
    internet: Unverified,
    wired_dhcp_epoch: None,
  }
  assert_eq(
    radio_snapshot(evidence, Some(status), Some(Current), Some(Confirm)),
    (evidence, Some(status)),
  )
  for
    (at, controller, request) in [
      (46UL, Some(@model.ControllerState::Current), None),
      (45UL, Some(Stale), None),
      (45UL, None, None),
      (39UL, Some(Current), None),
      (45UL, Some(Current), Some(@model.TrialAction::Apply)),
    ] {
    let (result, config) = radio_snapshot(
      { ..evidence, sampled_at: at, },
      Some(status),
      controller,
      request,
    )
    assert_eq(result.radio, Some({ ..observation, stations_known: false, }))
    assert_eq(config, Some({ ..status, stations: [], }))
  }
}
