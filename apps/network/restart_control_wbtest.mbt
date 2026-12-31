///|
/// Run against a disposable /run in a private user and mount namespace.
async test "isolated restart control rejects stale and trial requests before scoped replacement" {
  // Both scenarios bind the production socket in this disposable namespace.
  check_restart_admission()
  check_dns_replacement()
}

///|
async fn check_restart_admission() -> Unit {
  if @env.get_env_var("OPENLEPUS_CONTROL_ISOLATED") != Some("1") {
    return
  }
  guard RestartControl::open() is Some(control) else {
    fail("control listener unavailable")
  }
  defer control.close()
  let settings = alternative_settings()
  let owner = Persistence::new(wired_store, settings, false)
  owner.trial = Pending(@model.Settings::initial(), settings, 100, "test")
  let board = {
    ..wired_ports(Some("eth0"), Some("eth1")),
    services: Listeners::new(Lan, option=Some("native")),
  }
  board.services.dns.start()
  board.services.dhcp.start()
  let before = board.services.dhcp.snapshot()
  async fn exchange(packet : Bytes) -> Bytes {
    guard @roles.ControlPeer::connect() is Some(client) else {
      fail("control client unavailable")
    }
    defer client.close()
    guard client.send(packet) else { fail("control request not sent") }
    control.poll(board, owner)
    guard client.receive() is ControlPacket(reply) else {
      fail("control response unavailable")
    }
    reply
  }
  assert_eq(exchange(b"settled"), b"unavailable")
  let trial = owner.trial
  owner.trial = Confirmed(settings)
  assert_eq(exchange(b"settled"), b"settled")
  @fs.mkdir("/run/wifi")
  for
    path in [
      "/run/trial", "/run/confirm", "/run/wifi/request", "/run/wifi/confirm",
    ] {
    @fs.write_text(path, "queued")
    assert_eq(exchange(b"settled"), b"unavailable")
    @fs.remove(path)
  }
  let wifi : @model.WirelessSettings = {
    enabled: false,
    ssid: "test",
    password: "password",
  }
  let radio = Persistence::new(wireless_store, wifi, false)
  radio_owner.val = Some(radio)
  radio.trial = Pending(wifi, wifi, 100, "test")
  assert_eq(exchange(b"settled"), b"unavailable")
  radio.trial = Confirmed(wifi)
  assert_eq(exchange(b"settled"), b"settled")
  radio_owner.val = None
  owner.trial = trial
  let snapshot = @json.parse(@utf8.decode(exchange(b"snapshot")[:]))
  guard snapshot
    is { "owner": String(generation), "lan-dhcpd": Null, "lan-dnsd": Null, .. } else {
    fail("invalid control snapshot")
  }
  assert_eq(generation, control.generation)
  let request : @service.RestartRequest = {
    owner: control.generation,
    operation: "request-1",
    target: LanDhcp,
    epoch: before.epoch,
  }
  let query = @utf8.encode("result " + request.encode())
  assert_eq(exchange(query), b"unavailable")
  // The firmware writer and this owner open the same inode independently.
  guard @roles.ChangeLease::acquire() is Acquired(writer) else {
    fail("writer lease unavailable")
  }
  assert_eq(exchange(@utf8.encode(request.encode())), b"busy")
  writer.close()
  assert_eq(exchange(@utf8.encode(request.encode())), b"unavailable")
  assert_eq(
    exchange(@utf8.encode({ ..request, owner: "old-owner", }.encode())),
    b"stale",
  )
  assert_eq(exchange(b"malformed"), b"invalid")
  assert_eq(
    control.gate.admit(request, epoch=before.epoch, available=true),
    Accepted,
  )
  assert_true(control.gate.finish(request, RestartFailed))
  assert_eq(exchange(query), b"failed")
  assert_eq(exchange(@utf8.encode(request.encode())), b"failed")
  assert_eq(exchange(@utf8.encode(request.encode())), b"failed")
  assert_eq(
    exchange(@utf8.encode({ ..request, target: LanDns, }.encode())),
    b"conflict",
  )
  @async.with_timeout(4000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => {
        for ;; {
          control.poll(board, owner)
          @async.sleep(5)
        }
      })
      assert_eq(@restart.restart(LanDhcp), Result(Unavailable))
    })
  })
  assert_eq(board.services.dhcp.snapshot(), before)
  assert_eq(owner.trial.status().1, 100)
}

///|
/// The named provider is a disposable process fixture in a private /usr/sbin;
/// it does not open a network socket. ARM64 client verification remains needed.
async fn check_dns_replacement() -> Unit {
  if @env.get_env_var("OPENLEPUS_CONTROL_ISOLATED") != Some("1") ||
    @env.get_env_var("OPENLEPUS_CONTROL_DNS_FIXTURE") != Some("1") {
    return
  }
  guard RestartControl::open() is Some(control) else {
    fail("control listener unavailable")
  }
  defer control.close()
  let settings = alternative_settings()
  let owner = Persistence::new(wired_store, settings, false)
  let board = {
    ..wired_ports(Some("eth0"), Some("eth1")),
    services: Listeners::new(Lan, option=Some("native")),
  }
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      board.services.attach(group)
      board.services.dns.start()
      board.services.dhcp.start()
      let peer = board.services.dhcp.snapshot()
      let old = test_channel(group, board.services)
      board.services.channel = Some(old)
      group.spawn_bg(no_wait=true, () => {
        for ;; {
          control.poll(board, owner)
          @async.sleep(5)
        }
      })
      assert_eq(@diagnostics.service_command(["restart", "lan-dnsd"]), 0)
      assert_true(old.owner.child().try_wait() is Some(_))
      guard board.services.channel is Some(replacement) else {
        fail("replacement DNS child missing")
      }
      assert_true(replacement.owner.child().pid != old.owner.child().pid)
      assert_true(replacement.owner.child().try_wait() is None)
      assert_eq(board.services.dhcp.snapshot(), peer)
      board.services.retire(Dns)
      assert_true(replacement.owner.child().try_wait() is Some(_))
    })
  })
}
