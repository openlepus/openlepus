///|
async test "a malformed trial is discarded and cannot prevent a subsequent request" {
  let root = @fs.tmpdir(prefix="openlepus-inbox")
  defer @fs.remove(root, recursive=true)
  let inbox = { ..wired, path: root + "/request", confirmation: root + "/ack", }
  assert_false(inbox.claim())
  let owner = inbox.generation()
  @fs.write_text(inbox.path, "{")
  assert_eq(inbox.request(), None)
  assert_false(inbox.pending())
  let settings = @model.Settings::initial()
  inbox.submit(settings, owner)
  assert_eq(inbox.request(), Some(settings))
  assert_true(inbox.pending())
  assert_eq(inbox.queued(0), Some(Apply))
  assert_eq(inbox.queued(90), None)
  inbox.finish()
  assert_false(inbox.pending())
  let id = new_id()
  for (trial_id, deadline) in [(new_id(), 90), (id, 89), (id, 90)] {
    let ack : @model.Confirmation = { trial_id, deadline, }
    @fs.write_text(inbox.confirmation, ack.encode())
    assert_eq(inbox.queued(90), Some(Confirm))
    assert_eq(inbox.queued(0), None)
    assert_eq(inbox.take_confirmation(id, 90), trial_id == id && deadline == 90)
    assert_false(inbox.take_confirmation(id, 90))
  }
}

///|
async test "a new radio owner drops stale work and rejects an old confirmation at an identical deadline" {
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
  assert_false(inbox.claim())
  let old = inbox.generation()
  inbox.submit(settings, old)
  let first : @model.Confirmation = { trial_id: new_id(), deadline: 30, }
  @fs.write_text(inbox.confirmation, first.encode())
  assert_true(inbox.claim())
  assert_false(inbox.pending() || @fs.exists(inbox.confirmation))
  inbox.submit(settings, old)
  assert_true(inbox.request() is None)
  assert_false(inbox.pending())
  inbox.submit(settings, inbox.generation())
  guard inbox.request() is Some(active) else { fail("missing request") }
  assert_eq(active.ssid, settings.ssid)
  assert_false(active.enabled)
  inbox.finish()
  let next = { ..first, trial_id: new_id(), }
  for body in ["30", first.encode(), next.encode()] {
    @fs.write_text(inbox.confirmation, body)
    assert_eq(inbox.take_confirmation(next.trial_id, 30), body == next.encode())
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
