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
test "admission checks native columns before ignoring blank reference rows" {
  let plan = @model.Settings::initial()
  let pool = "#pool 0 1 0 0 3 4"
  let current = "1 02:00:00:00:00:ab 10.42.0.1 peer * * 600"
  let malformed = " ".repeat(6)
  for blank in ["", " ", "\t", " ".repeat(5), " ".repeat(7)] {
    assert_false(conflicts(plan, [pool, blank], 600UL, 99UL))
  }
  assert_true(conflicts(plan, [pool, current, malformed], 600UL, 99UL))
  for rows in [[pool, malformed], [pool, malformed, current]] {
    try conflicts(plan, rows, 600UL, 99UL) catch {
      _ => ()
    } noraise {
      _ => fail("ignored a seven-column record without an owner")
    }
  }
}

///|
test "display collapses a repeated lease but admission protects each native grant" {
  let plan = @model.Settings::initial()
  let current = "1 02:00:00:00:00:AB 10.42.0.1 current * * 600"
  let old = "1 02:00:00:00:00:ab 10.42.0.1 old 0102 70656572 500"
  let lines = [current, old]
  let rows = parse_leases(lines).0
  assert_eq(rows.length(), 1)
  assert_eq(rows[0].lease.name, "old")
  assert_eq(rows[0].at(600UL, 99UL).lifetime(Some(99UL)), Expired)
  assert_true(conflicts(plan, lines, 600UL, 99UL))
  assert_false(conflicts(plan, lines, 601UL, 0UL))
  // Distinguish an observed conflict from unavailable storage.
  assert_true(conflicts(plan, ["#pool 0", current], 600UL, 99UL))
  try conflicts(plan, ["#pool 0", old], 600UL, 99UL) catch {
    _ => ()
  } noraise {
    _ => fail("ignored invalid pool metadata without an active conflict")
  }
  // Reference files have no boot deadline. The last row for the same
  // owner and address determines the lifetime, including legacy rows.
  let active = "101 02:00:00:00:00:AB 10.42.0.1 active *"
  let expired = "100  02:00:00:00:00:ab 10.42.0.1 *"
  assert_false(conflicts(plan, [active, expired], 1UL, 100UL))
  assert_true(conflicts(plan, [expired, active], 1UL, 100UL))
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

///|
test "extra separators preserve the boot deadline of each native grant" {
  let plan = @model.Settings::initial()
  let pool = "#pool 0 1 0 0 3 4"
  let lease = "02:00:00:00:00:AB 10.42.0.1 current * * 600"
  let old = "1 02:00:00:00:00:ab 10.42.0.1 old * * 500"
  for
    line in [
      "1 " + lease,
      "1  " + lease,
      "  1 " + lease + " ",
      "1 02:00:00:00:00:AB 10.42.0.1 current * *  600",
    ] {
    assert_true(conflicts(plan, [pool, line], 600UL, 99UL))
    assert_true(conflicts(plan, [pool, line, old], 600UL, 99UL))
    assert_false(conflicts(plan, [pool, line], 601UL, 0UL))
  }
}

///|
test "DNS scopes require a current owner and independent settled settings" {
  let wifi : @model.WirelessStatus = {
    enabled: true,
    ssid: "lab",
    stations: [],
    deadline: 0,
    trial_id: None,
    notice: Quiet,
  }
  let current = Some(@model.Current)
  assert_eq(dns_scopes(false, current, 0, Some(wifi)), (false, false))
  for owner in [None, Some(@model.ControllerState::Stale)] {
    assert_eq(dns_scopes(true, owner, 0, Some(wifi)), (false, false))
  }
  assert_eq(dns_scopes(true, current, 0, Some(wifi)), (true, true))
  assert_eq(dns_scopes(true, current, 1, Some(wifi)), (false, true))
  assert_eq(dns_scopes(true, current, 0, None), (true, false))
  assert_eq(
    dns_scopes(true, current, 0, Some({ ..wifi, enabled: false, })),
    (true, false),
  )
  assert_eq(
    dns_scopes(true, current, 0, Some({ ..wifi, deadline: 1, })),
    (true, false),
  )
}
