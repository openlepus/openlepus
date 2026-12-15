///|
async test "a malformed trial is discarded and cannot prevent a subsequent request" {
  let root = @fs.tmpdir(prefix="openlepus-inbox")
  defer @fs.remove(root, recursive=true)
  let inbox = { ..wired, path: root + "/request", confirmation: root + "/ack", }
  @fs.write_text(inbox.path, "{")
  assert_eq(inbox.request(), None)
  assert_false(inbox.pending())
  let settings = @model.Settings::initial()
  inbox.submit(settings)
  assert_eq(inbox.request(), Some(settings))
  assert_true(inbox.pending())
  assert_eq(inbox.queued(0), Some(Apply))
  assert_eq(inbox.queued(90), None)
  inbox.finish()
  assert_false(inbox.pending())
  for
    (address, deadline) in [
      ("10.42.0.99", 90),
      (settings.lan, 89),
      (settings.lan, 90),
    ] {
    let token = (inbox.token)({ ..settings, lan: address, }, deadline)
    @fs.write_text(inbox.confirmation, token)
    assert_eq(inbox.queued(90), Some(Confirm))
    assert_eq(inbox.queued(0), None)
    assert_eq(
      inbox.take_confirmation(settings, 90),
      address == settings.lan && deadline == 90,
    )
    assert_false(inbox.take_confirmation(settings, 90))
  }
}

///|
async test "wireless confirmation needs only the active deadline" {
  let root = @fs.tmpdir(prefix="openlepus-radio")
  defer @fs.remove(root, recursive=true)
  let inbox = {
    ..wireless,
    path: root + "/request",
    confirmation: root + "/ack",
  }
  let settings : @model.WirelessSettings = {
    ssid: "lab",
    enabled: false,
    password: "",
  }
  inbox.submit(settings)
  guard inbox.request() is Some(active) else { fail("missing request") }
  assert_eq(active.ssid, settings.ssid)
  assert_false(active.enabled)
  inbox.finish()
  for n in [0, 29, 30] {
    @fs.write_text(inbox.confirmation, wireless_token(n))
    assert_eq(inbox.take_confirmation(active, 30), n == 30)
  }
}

///|
async test "network and firmware changes are mutually exclusive and release on error" {
  let root = @fs.tmpdir(prefix="openlepus-gate")
  defer @fs.remove(root, recursive=true)
  let state = State(root)
  state.checkpoint(@metrics.uptime_seconds())
  let nested = state.with_change(
    Outcome::Busy,
    unavailable=ControllerUnavailable,
    () => {
      state.with_change(Outcome::Busy, unavailable=ControllerUnavailable, () => {
        Saving
      })
    },
  )
  assert_eq(nested, Busy)
  try
    state.with_change(false, unavailable=false, () => fail("interrupted"))
  catch {
    _ => ()
  } noraise {
    _ => fail("swallowed the write failure")
  }
  assert_true(state.with_change(false, unavailable=false, () => true))
}
