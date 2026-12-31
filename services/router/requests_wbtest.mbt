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
    submit_owned(inbox.confirmation, owner, ack.encode(), None)
    assert_eq(inbox.queued(90), Some(Confirm))
    assert_eq(inbox.queued(0), None)
    let accepted = trial_id == id && deadline == 90
    assert_eq(inbox.read_confirmation(id, 90), accepted)
    assert_eq(inbox.confirming(), accepted)
    if accepted {
      inbox.finish_confirmation()
    }
    assert_false(inbox.read_confirmation(id, 90))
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
  // A delayed manager can publish after the new owner has cleared both slots.
  @fs.write_text(inbox.confirmation, first.encode())
  assert_false(inbox.read_confirmation(first.trial_id, first.deadline))
  assert_false(inbox.confirming())
  let stale = new_id()
  submit_owned(inbox.confirmation, old, first.encode(), Some(stale))
  let received : Array[String?] = []
  assert_false(
    inbox.read_confirmation(first.trial_id, first.deadline, operation=id => {
      received.push(id)
    }),
  )
  assert_true(received.is_empty())
  assert_false(inbox.confirming())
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
    submit_owned(inbox.confirmation, inbox.generation(), body, None)
    let accepted = body == next.encode()
    assert_eq(inbox.read_confirmation(next.trial_id, 30), accepted)
    if accepted {
      inbox.finish_confirmation()
    }
  }
}

///|
async test "only a matching private request can carry a correlation ID" {
  let root = @fs.tmpdir(prefix="openlepus-operation")
  defer @fs.remove(root, recursive=true)
  let inbox = { ..wired, path: root + "/request", confirmation: root + "/ack", }
  ignore(inbox.claim())
  let id = new_id()
  let trial_id = new_id()
  let received : Array[String?] = []
  let value = @model.Settings::initial()
  inbox.submit(value, new_id(), operation=Some(id))
  assert_eq(inbox.request(operation=op => received.push(op)), None)
  inbox.submit(value, inbox.generation(), operation=Some(id))
  assert_eq(inbox.request(operation=op => received.push(op)), Some(value))
  inbox.finish()
  let ack : @model.Confirmation = { trial_id, deadline: 60, }
  for token in [id, trial_id] {
    submit_owned(inbox.confirmation, inbox.generation(), ack.encode(), Some(id))
    assert_eq(
      inbox.read_confirmation(token, 60, operation=op => received.push(op)),
      token == trial_id,
    )
  }
  assert_eq(inbox.queued(60), Some(Confirm))
  inbox.finish_confirmation()
  assert_eq(inbox.queued(60), None)
  assert_eq(received, [Some(id), Some(id)])
  assert_eq(tagged("{}", Some("private\nsetting")), "{}")
  assert_eq(untagged("{}"), (None, "{}"))
}

///|
async test "another browser cannot replace a queued or in-progress confirmation" {
  let root = @fs.tmpdir(prefix="openlepus-confirm")
  defer @fs.remove(root, recursive=true)
  let inbox = { ..wired, path: root + "/request", confirmation: root + "/ack", }
  let ack : @model.Confirmation = { trial_id: new_id(), deadline: 60, }
  ignore(inbox.claim())
  let first = new_id()
  let retry = new_id()
  let received : Array[String?] = []
  async fn submit(id : String) -> Outcome {
    inbox.with_confirmation_slot(() => {
      submit_owned(
        inbox.confirmation,
        inbox.generation(),
        ack.encode(),
        Some(id),
      )
      Saving
    })
  }
  async fn consume() -> Bool {
    inbox.read_confirmation(ack.trial_id, 60, operation=op => received.push(op))
  }
  assert_eq(submit(first), Saving)
  assert_eq(submit(retry), Busy)
  assert_true(consume())
  assert_eq(submit(retry), Busy)
  guard inbox.read_owned(inbox.confirmation) is Some(body) else {
    fail("lost confirmation")
  }
  assert_eq(untagged(body).0, Some(first))
  // A published pre-rename failure permits an explicit retry.
  inbox.finish_confirmation()
  assert_false(consume())
  assert_eq(submit(retry), Saving)
  assert_true(consume())
  inbox.finish_confirmation()
  assert_eq(received, [Some(first), Some(retry)])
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

///|
async test "a delivered request alone cannot resume a wired trial" {
  let root = @fs.tmpdir(prefix="openlepus-takeover")
  defer @fs.remove(root, recursive=true)
  let state = State(root)
  let inbox = {
    ..wired,
    path: root + "/trial",
    confirmation: root + "/confirm",
  }
  let saved = @model.Settings::initial()
  let candidate = { ..saved, last: "10.42.0.160", }
  let id = new_id()
  assert_false(inbox.claim())
  let old = inbox.generation()
  state.publish(Storage(Wired, Ready))
  state.publish(Storage(Wireless, Ready))
  inbox.submit(candidate, old)
  assert_eq(inbox.request(), Some(candidate))
  assert_true(state.interrupted_wired(saved, now=10) is None)
  state.publish(
    Wired(
      candidate,
      uplink=candidate.initial_uplink(),
      deadline=40,
      trial_id=Some(id),
      setup_lan=Some(saved.lan),
    ),
  )
  assert_true(inbox.claim())
  guard state.interrupted_wired(saved, now=10) is Some(resumed) else {
    fail("published trial lost at takeover")
  }
  assert_eq(resumed.status(), (candidate, 40))
  assert_eq(resumed.id(), Some(id))
  assert_eq(resumed.saved(), saved)
  for now in [9, 40, 41] {
    assert_true(state.interrupted_wired(saved, now~) is None)
  }
  assert_true(state.interrupted_wired(candidate, now=20) is None)
  let token : @model.Confirmation = { trial_id: id, deadline: 40, }
  submit_owned(inbox.confirmation, old, token.encode(), None)
  assert_false(inbox.read_confirmation(id, 40))
  let faults : Array[@model.StorageState] = [
    SyncPending,
    RestoreFailed,
    Unknown,
    WriteFailed,
  ]
  for fault in faults {
    state.publish(Storage(Wired, fault))
    assert_true(state.interrupted_wired(saved, now=20) is None)
  }
  state.publish(Storage(Wired, Ready))
  @fs.write_text(state.path(Active), "{")
  assert_true(state.interrupted_wired(saved, now=20) is None)
}
