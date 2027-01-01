///|
test "a standalone wired image requires both workers with no service override" {
  let profile = direct_services(None, dhcp=true, dns=true, reference=false)
  assert_eq(profile, Some("native"))
  let state = State("/run", profile~)
  assert_true(state.native_dns() && state.leases.native)
  assert_eq(state.leases.pidfile, "dhcp.pid")
  for
    (requested, dhcp, dns, reference) in [
      (None, false, false, false),
      (None, true, false, false),
      (None, false, true, false),
      (None, true, true, true),
      (None, false, false, true),
      (Some("unknown"), false, false, true),
      (Some("native"), true, true, true),
      (Some("combined"), true, false, true),
      (Some("split"), false, true, true),
      (Some("dns"), true, false, true),
      (Some("dhcp"), false, false, true),
      (Some("native"), true, true, false),
      (Some("split"), true, true, false),
    ] {
    try direct_services(requested, dhcp~, dns~, reference~) catch {
      _ => ()
    } noraise {
      _ => fail("accepted a missing or conflicting provider")
    }
  }
  for
    (name, dhcp, dns) in [
      ("combined", false, false),
      ("split", false, false),
      ("dhcp", true, false),
      ("dns", false, true),
    ] {
    assert_eq(
      direct_services(Some(name), dhcp~, dns~, reference=true),
      Some(name),
    )
  }
  assert_eq(
    direct_services(None, dhcp=true, dns=true, reference=false, image=Board),
    Some("native"),
  )
  for requested in [None, Some("native"), Some("combined")] {
    try
      direct_services(
        requested,
        dhcp=false,
        dns=false,
        reference=true,
        image=Board,
      )
    catch {
      _ => ()
    } noraise {
      _ => fail("reference image admitted on board ports")
    }
  }
}

///|
test "direct radio guests require the requested workers before discovery" {
  fn select(requested : String?, reference : Bool) -> String? raise {
    direct_services(
      requested,
      dhcp=!reference,
      dns=!reference,
      reference~,
      image=RadioLab,
    )
  }
  assert_eq(select(Some("native"), false), Some("native"))
  assert_eq(select(Some("combined"), true), Some("combined"))
  for
    (requested, reference) in [
      (None, false),
      (None, true),
      (Some("other"), true),
      (Some("native"), true),
      (Some("combined"), false),
    ] {
    try select(requested, reference) catch {
      _ => ()
    } noraise {
      _ => fail("radio profile did not identify its workers")
    }
  }
}

///|
async test "a manager can reconstruct port roles and reservations independently of the radio" {
  let root = @fs.tmpdir(prefix="openlepus-ports")
  defer @fs.remove(root, recursive=true)
  let state = State(root)
  let reader = State(root)
  let wireless : @model.IPv4Interface = { address: "10.43.0.1", prefix: 24, }
  for wireless_subnet in [Some(wireless), None] {
    state.publish(Ports(wan="eth1", lan="eth0", wireless_subnet~))
    let board = reader.ports()
    assert_eq(
      (board.wan, board.lan, board.wireless_subnet),
      ("eth1", "eth0", wireless_subnet),
    )
  }
}

///|
async test "only the reviewed boot and an idle radio can authorize a restart" {
  let root = @fs.tmpdir(prefix="openlepus-restart")
  defer @fs.remove(root, recursive=true)
  @fs.mkdir(root + "/wifi")
  let owner = State(root)
  let session = new_id()
  let replacement = State(root)
  let request : @model.RestartRequest = { restart: session, }
  assert_false(replacement.restart_allowed(request, Some(session)))
  let observation : @model.RadioObservation = {
    source: Inventory,
    state: Absent,
    at: 10UL,
    stations_known: false,
  }
  owner.publish(Wireless(None, observation))
  assert_true(replacement.restart_allowed(request, Some(session)))
  assert_false(replacement.restart_allowed(request, None))
  assert_false(replacement.restart_allowed(request, Some(new_id())))
  let status : @model.WirelessStatus = {
    enabled: false,
    ssid: "lab",
    stations: [],
    notice: Quiet,
    deadline: 15,
    trial_id: Some("trial"),
  }
  owner.publish(Wireless(Some(status), { ..observation, state: Disabled, }))
  assert_false(replacement.restart_allowed(request, Some(session)))
}

///|
async test "updates require a present idle radio or fresh confirmed absence" {
  let root = @fs.tmpdir(prefix="openlepus-update-radio")
  defer @fs.remove(root, recursive=true)
  @fs.mkdir(root + "/wifi")
  let owner = State(root)
  assert_false(owner.update_radio_ready(40UL))
  let observation : @model.RadioObservation = {
    source: Inventory,
    state: Absent,
    at: 39UL,
    stations_known: false,
  }
  owner.publish(Wireless(None, observation))
  assert_true(owner.update_radio_ready(40UL))
  assert_false(owner.update_radio_ready(45UL))
  assert_false(owner.update_radio_ready(38UL))
  owner.publish(Wireless(None, { ..observation, state: Unknown, }))
  assert_false(owner.update_radio_ready(40UL))
  owner.publish(Wireless(None, { ..observation, source: AccessPoint, }))
  assert_false(owner.update_radio_ready(40UL))
  let status : @model.WirelessStatus = {
    enabled: false,
    ssid: "lab",
    stations: [],
    notice: Quiet,
    deadline: 0,
    trial_id: None,
  }
  owner.publish(Wireless(Some(status), { ..observation, state: Disabled, }))
  assert_true(owner.update_radio_ready(40UL))
  owner.publish(
    Wireless(Some({ ..status, deadline: 45, trial_id: Some("trial"), }), {
      ..observation,
      state: Disabled,
    }),
  )
  assert_false(owner.update_radio_ready(40UL))
}

///|
async test "atomic public status wakes a watcher but private requests and repeats do not" {
  let root = @fs.tmpdir(prefix="openlepus-state")
  defer @fs.remove(root, recursive=true)
  @fs.mkdir(root + "/wifi")
  let state = State(root)
  // A file replacement can deliver more than one batch. Subscribe before
  // each action so a previous batch cannot satisfy the next assertion.
  async fn expect_change(event : Event) -> Unit {
    let watcher = state.watcher()
    defer watcher.close()
    state.publish(event)
    @async.with_timeout(2000, () => watcher.wait_any())
  }

  async fn expect_quiet(action : async () -> Unit) -> Unit {
    let watcher = state.watcher()
    defer watcher.close()
    action()
    assert_eq(@async.with_timeout_opt(100, () => watcher.wait()), None)
  }

  let ping : @model.GatewayPing = {
    target: "192.0.2.1",
    result: Reply,
    at: 15UL,
  }
  expect_change(Gateway(ping))
  assert_eq(state.gateway(ping.target), Some(ping))
  let renewed = { ..ping, at: 17UL, }
  expect_quiet(() => {
    state.publish(Gateway(renewed))
    replace(root + "/wifi/request", "private", permission=0o600)
  })
  assert_eq(state.gateway(ping.target), Some(renewed))
  let status : @model.WirelessStatus = {
    enabled: true,
    ssid: "test",
    stations: [],
    notice: Quiet,
    deadline: 0,
    trial_id: None,
  }
  let observation : @model.RadioObservation = {
    source: AccessPoint,
    state: Ready,
    at: 15UL,
    stations_known: true,
  }
  expect_change(Wireless(Some(status), observation))
  let radio = state.radio()
  assert_eq(radio.status, Some(status))
  assert_eq(radio.observation, observation)
  let refreshed = { ..observation, at: 16UL, }
  expect_quiet(() => state.publish(Wireless(Some(status), refreshed)))
  assert_eq(state.radio().observation, refreshed)
  expect_change(Wireless(Some({ ..status, deadline: 52, }), refreshed))
  let lan : @model.ServiceStatus = {
    service: LanDhcpDns,
    condition: Ready,
    at: Some(15UL),
    repairs: 0UL,
  }
  expect_change(Health(Wired, [lan]))
  let fresh = { ..lan, at: Some(17UL), }
  expect_quiet(() => state.publish(Health(Wired, [fresh])))
  assert_eq(state.health(), Some([fresh]))
  expect_change(Health(Wired, [{ ..fresh, repairs: 1UL, }]))
  let settings = @model.Settings::initial()
  expect_change(
    Wired(
      settings,
      uplink=settings.initial_uplink(),
      deadline=123,
      trial_id=Some("test"),
      setup_lan=Some(settings.lan),
    ),
  )
  let first = State(root).active()
  assert_eq(first.setup_lan, Some(settings.lan))
  assert_eq(
    (first.deadline, first.trial_id, first.settings),
    (123, Some("test"), settings),
  )
  expect_change(
    Wired(
      settings,
      uplink=settings.initial_uplink(),
      deadline=0,
      trial_id=None,
      setup_lan=None,
    ),
  )
  let last = state.active()
  assert_eq(last.setup_lan, None)
  assert_eq((last.deadline, last.trial_id, last.settings), (0, None, settings))
}

///|
test "active settings require a complete record and a nonnegative deadline" {
  let settings = @model.Settings::initial()
  let body = settings.encode()
  for
    record in [
      "",
      "0",
      body,
      "0\n",
      "-1\n" + body,
      "bad\n" + body,
      "{\"deadline\":30,\"settings\":" + body + "}",
      "{\"deadline\":0,\"trial_id\":\"old\",\"settings\":" + body + "}",
      "{\"deadline\":-1,\"trial_id\":\"old\",\"settings\":" + body + "}",
    ] {
    try decode_active(record) catch {
      _ => ()
    } noraise {
      _ => fail("invalid active settings accepted")
    }
  }
}

///|
async test "active leases survive manager replacement without changing the trial identity or deadline" {
  let initial = @model.Settings::initial()
  let legacy = decode_active(
    "{\"deadline\":0,\"settings\":" + initial.encode() + "}",
  )
  assert_eq(legacy.uplink, None)
  assert_eq(legacy.setup_lan, None)
  let settings = { ..initial, wan_mode: Dhcp, }
  let root = @fs.tmpdir(prefix="openlepus-uplink")
  defer @fs.remove(root, recursive=true)
  let owner = State(root)
  for expires_at in [70UL, 100UL] {
    let link = settings
      .lease(
        { address: "198.51.100.60", prefix: 25, },
        gateway="198.51.100.1",
        resolver="203.0.113.54",
        expires_at~,
        wireless=None,
      )
      .unwrap()
    owner.publish(
      Wired(
        settings,
        uplink=link,
        deadline=45,
        trial_id=Some("same"),
        setup_lan=Some(initial.lan),
      ),
    )
    let active = State(root).active()
    assert_eq(active.setup_lan, Some(initial.lan))
    assert_eq((active.trial_id, active.deadline), (Some("same"), 45))
    assert_eq(active.uplink, Some(link))
    assert_eq(active.settings, settings)
    assert_false(active.settings.encode().contains("198.51.100.60"))
  }
}

///|
async test "new managers reconstruct health across repairs, trials and missing producers" {
  let root = @fs.tmpdir(prefix="openlepus-health")
  defer @fs.remove(root, recursive=true)
  @fs.mkdir(root + "/wifi")
  let owner = State(root)
  let reader = State(root)
  let lan : @model.ServiceStatus = {
    service: LanDhcpDns,
    condition: Ready,
    at: Some(10UL),
    repairs: 0UL,
  }
  let ap : @model.ServiceStatus = {
    service: AccessPoint,
    condition: Unknown,
    at: Some(9UL),
    repairs: 2UL,
  }
  assert_eq(reader.health(), None)
  owner.publish(Health(Wired, [lan]))
  owner.publish(Health(Wireless, [ap]))
  assert_eq(reader.health(), Some([lan, ap]))
  let restored = { ..lan, repairs: 1UL, }
  owner.publish(Health(Wired, [restored]))
  assert_eq(reader.health(), Some([restored, ap]))
  owner.publish(Health(Wireless, []))
  assert_eq(reader.health(), Some([restored]))
  @fs.write_text(owner.path(WirelessHealth), "{")
  assert_eq(reader.health(), Some([restored]))
}

///|
async test "storage evidence survives manager restart and remains independent of control" {
  let root = @fs.tmpdir(prefix="openlepus-storage")
  defer @fs.remove(root, recursive=true)
  let owner = State(root)
  owner.checkpoint(@metrics.uptime_seconds())
  let manager = State(root)
  assert_false(manager.storage().allows(None))
  owner.publish(Storage(Wired, Ready))
  owner.publish(Storage(Wireless, SyncPending))
  assert_eq(manager.storage(), { wired: Ready, wireless: SyncPending, })
  assert_eq(manager.controller(), Some(Current))
  let restarted = State(root)
  assert_false(restarted.storage().allows(None))
  owner.publish(Storage(Wireless, Restored))
  assert_true(restarted.storage().allows(None))
  replace(owner.path(WiredStorage), "{")
  assert_false(restarted.storage().allows(None))
  assert_eq(restarted.controller(), Some(Current))
}
