///|
async test "atomic public status wakes a watcher but private requests and repeats do not" {
  let root = @fs.tmpdir(prefix="openlepus-state")
  defer @fs.remove(root, recursive=true)
  @fs.mkdir(root + "/wifi")
  let state : State = { root, previous: {}, }
  let watcher = state.watcher()
  defer watcher.close()
  state.publish(Link(true))
  @async.with_timeout(2000, () => watcher.wait_any())
  assert_eq(@fs.read_text(state.path(Link)), "up")
  state.publish(Link(true))
  replace(root + "/wifi/request", "private", permission=0o600)
  assert_true(@async.with_timeout_opt(100, () => watcher.wait_any()) is None)
  let status : @model.WirelessStatus = {
    enabled: true,
    ssid: "test",
    stations: [],
    notice: Quiet,
    deadline: 0,
  }
  state.publish(Wireless(status))
  @async.with_timeout(2000, () => watcher.wait_any())
  assert_eq(
    @model.WirelessStatus::decode(@fs.read_text(state.path(Wireless))),
    status,
  )
  let settings = @model.Settings::initial()
  state.publish(Wired(settings, deadline=123))
  @async.with_timeout(2000, () => watcher.wait_any())
  assert_eq(decode_active(@fs.read_text(state.path(Active))), (123, settings))
  state.publish(Wired(settings, deadline=0))
  @async.with_timeout(2000, () => watcher.wait_any())
  assert_eq(decode_active(@fs.read_text(state.path(Active))), (0, settings))
}

///|
test "active settings require a complete record and a nonnegative deadline" {
  let settings = @model.Settings::initial()
  let body = settings.encode()
  for deadline in [0, 30] {
    assert_eq(decode_active("\{deadline}\n\{body}"), (deadline, settings))
  }
  for record in ["", "0", body, "0\n", "-1\n" + body, "bad\n" + body] {
    try decode_active(record) catch {
      _ => ()
    } noraise {
      _ => fail("invalid active settings accepted")
    }
  }
}

///|
async test "new managers reconstruct health across repairs, trials and missing producers" {
  let root = @fs.tmpdir(prefix="openlepus-health")
  defer @fs.remove(root, recursive=true)
  @fs.mkdir(root + "/wifi")
  let owner : State = { root, previous: {}, }
  let reader : State = { root, previous: {}, }
  let lan : @model.ServiceStatus = {
    service: LanDhcpDns,
    condition: Ready,
    repairs: 0UL,
  }
  let ap : @model.ServiceStatus = {
    service: AccessPoint,
    condition: Unknown,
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
