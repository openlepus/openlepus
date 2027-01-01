///|
async test "a saved static plan survives an expired IPv4 trial until a new plan is confirmed" {
  let root = @fs.tmpdir(prefix="openlepus-trial")
  defer @fs.remove(root, recursive=true)
  let store = { ..wired_store, root, }
  let confirmed = alternative_settings()
  @fs.write_text(store.path(), confirmed.encode())
  let owner = wired_owner(store, recovery=false)
  assert_false(owner.setup)
  assert_eq(owner.trial.status(), (confirmed, 0))
  let candidate = @model.Settings::initial()
  let applied = []
  owner.begin(candidate, uptime())
  assert_eq(
    owner.advance(confirm=(_, _, _) => false, apply=value => applied.push(value)),
    Restore(confirmed),
  )
  assert_eq(applied, [confirmed])
  assert_eq(owner.trial.status(), (confirmed, 0))
  assert_eq(@fs.read_text(store.path()), confirmed.encode())
  owner.begin(candidate, uptime() + @model.NETWORK_TRIAL_SECONDS)
  assert_eq(
    owner.advance(confirm=(_, _, _) => true, apply=_ => {
      fail("unexpected rollback")
    }),
    Persist(candidate),
  )
  assert_eq(store.read(), (Some(candidate), false))
}

///|
async test "failed writes preserve the confirmed record and allow a later save" {
  let root = @fs.tmpdir(prefix="openlepus-store")
  defer @fs.remove(root, recursive=true)
  let store = { ..wired_store, root, }
  let good = @model.Settings::initial()
  assert_eq(store.read(), (None, false))
  assert_eq(store.save(good, good), Ready)
  let next = { ..good, allow_http: false, }
  let temp = store.path() + ".tmp"
  @fs.mkdir(temp)
  @fs.write_text(temp + "/occupied", "test")
  assert_eq(store.save(next, good), WriteFailed)
  assert_eq(store.read(), (Some(good), false))
  @fs.remove(temp, recursive=true)
  assert_eq(store.save(next, good), Ready)
  assert_eq(store.read(), (Some(next), false))
  @fs.write_text(temp, "interrupted")
  store.reset()
  assert_eq(store.read(), (None, false))
  assert_false(@fs.exists(temp))
}

///|
async test "first save protects boot defaults before replacement and never trusts an interrupted candidate" {
  let root = @fs.tmpdir(prefix="openlepus-first-save")
  defer @fs.remove(root, recursive=true)
  let good = @model.Settings::initial()
  let next = { ..good, allow_http: false, }
  for step in [StoreStep::Backup, Write, Rename, Sync] {
    let store = {
      ..wired_store,
      root,
      inject: Some(point => if point == step { fail("injected failure") }),
    }
    store.reset()
    assert_eq(
      store.save(next, good),
      if step == Sync {
        SyncPending
      } else {
        WriteFailed
      },
    )
    assert_eq(@fs.exists(store.path()), step == Sync)
    assert_eq(store.read(), (Some(good), true))
    let restarted = { ..store, inject: None, }
    restarted.recover(good)
    assert_eq(restarted.read(), (Some(good), false))
    assert_eq(restarted.save(next, good), Ready)
    assert_eq(restarted.read(), (Some(next), false))
  }
}

///|
async test "failure to sync marker removal cannot acknowledge success or trigger a late rollback" {
  let root = @fs.tmpdir(prefix="openlepus-flush")
  defer @fs.remove(root, recursive=true)
  let failing = Ref(true)
  let store = {
    ..wired_store,
    root,
    inject: Some(point => {
      if failing.val && point == Cleanup {
        fail("final sync unavailable")
      }
    }),
  }
  let good = @model.Settings::initial()
  let next = { ..good, allow_http: false, }
  assert_eq(store.save(next, good), SyncPending)
  assert_false(@fs.exists(store.path() + ".prev"))
  let owner = Persistence::new(store, good, false)
  owner.begin(next, 1)
  owner.state = SyncPending
  async fn tick() -> @service.Decision[@model.Settings] {
    owner.advance(confirm=(_, _, _) => fail("rechecked confirmation"), apply=_ => {
      fail("unexpected rollback")
    })
  }
  assert_eq(tick(), Keep)
  assert_true(owner.retry_at > 0L)
  assert_false(owner.can_apply())
  assert_eq(owner.trial.status(), (next, 1))
  failing.val = false
  owner.retry_at = 0L
  assert_eq(tick(), Persist(next))
  assert_true(owner.can_apply())
  assert_eq(store.read(), (Some(next), false))
}

///|
async test "restart follows the surviving marker, even for identical pending sync results" {
  let root = @fs.tmpdir(prefix="openlepus-restart")
  defer @fs.remove(root, recursive=true)
  let saved = alternative_settings()
  let next = @model.Settings::initial()
  assert_true(saved != next)
  for step in [StoreStep::Sync, Cleanup] {
    let store = { ..wired_store, root, }
    store.reset()
    assert_eq(store.save(saved, saved), Ready)
    let failing = {
      ..store,
      inject: Some(point => if point == step { fail("interrupted") }),
    }
    assert_eq(failing.save(next, saved), SyncPending)
    assert_eq(@fs.read_text(store.path()), next.encode())
    let restart = wired_owner(store, recovery=false)
    let backup = step == Sync
    assert_eq(restart.trial.status(), (if backup { saved } else { next }, 0))
    assert_eq(restart.trial.id(), None)
    assert_eq(restart.can_apply(), !backup)
    let decision = restart.advance(
      confirm=(_, _, _) => fail("no live confirmation after restart"),
      apply=_ => fail("repair should touch disk only"),
    )
    assert_eq(decision, if backup { Restore(saved) } else { Keep })
    assert_true(restart.can_apply())
    let again = wired_owner(store, recovery=false)
    assert_eq(again.trial.status(), restart.trial.status())
    assert_false(@fs.exists(store.path() + ".prev"))
  }
}

///|
async test "radio recovery keeps private settings and retries disk work without reapplying the AP" {
  let root = @fs.tmpdir(prefix="openlepus-radio-record")
  defer @fs.remove(root, recursive=true)
  let fault : Ref[StoreStep?] = Ref(None)
  let store = {
    ..wireless_store,
    root,
    inject: Some(step => if fault.val == Some(step) { fail("injected failure") }),
  }
  let good : @model.WirelessSettings = {
    enabled: true,
    ssid: "original",
    password: "test-only",
  }
  let candidate = { ..good, ssid: "trial", }
  assert_eq(store.save(good, good), Ready)
  fault.val = Some(Sync)
  assert_eq(store.save(candidate, good), SyncPending)
  let (selected, interrupted) = store.read()
  guard selected is Some(value) else { fail("lost saved settings") }
  assert_true(
    interrupted && value.ssid == good.ssid && value.password == good.password,
  )
  let owner = Persistence::new(store, value, interrupted)
  assert_false(owner.can_apply())
  fault.val = Some(Restore)
  let applications = Ref(0)
  let reapply : async (@model.WirelessSettings) -> Unit = _ => {
    applications.val += 1
  }
  assert_true(owner.rollback(reapply) is Keep)
  assert_true(owner.state == RestoreFailed && !owner.can_apply())
  assert_true(store.read().1)
  fault.val = None
  assert_true(owner.rollback(reapply) is Restore(_))
  assert_eq(owner.state, Restored)
  assert_eq(applications.val, 0)
  owner.begin(candidate, 10)
  fault.val = Some(Rename)
  owner.state = store.save(candidate, good)
  assert_eq(owner.state, WriteFailed)
  fault.val = Some(Sync)
  assert_true(owner.rollback(reapply) is Keep)
  let (active, deadline) = owner.trial.status()
  assert_true(active.ssid == good.ssid && deadline == 0)
  assert_eq(owner.state, RestoreFailed)
  assert_false(owner.can_apply())
  assert_true(owner.rollback(reapply) is Keep)
  assert_eq(applications.val, 1)
  fault.val = None
  assert_true(owner.rollback(reapply) is Restore(_))
  assert_eq(applications.val, 1)
  assert_true(owner.can_apply())
  assert_false(store.read().1)
  assert_true(store.read().0 is Some({ ssid: "original", .. }))
}

///|
async test "saved defaults, custom plans and wireless-only settings skip first setup" {
  let root = @fs.tmpdir(prefix="openlepus-configured")
  defer @fs.remove(root, recursive=true)
  let store = { ..wired_store, root, }
  let radio = { ..wireless_store, root, }
  let defaults = @model.Settings::initial()
  let wifi : @model.WirelessSettings = {
    enabled: true,
    ssid: "home",
    password: "test-only",
  }
  for suffix in ["", ".prev"] {
    for value in [defaults, alternative_settings()] {
      @fs.write_text(store.path() + suffix, value.encode())
      let owner = wired_owner(store, recovery=false)
      assert_false(owner.setup)
      assert_eq(owner.trial.status(), (value, 0))
      store.reset()
    }
    @fs.write_text(radio.path() + suffix, wifi.encode())
    assert_false(wired_owner(store, recovery=false).setup)
    // The wired owner must not need to read wireless credentials.
    @fs.write_text(radio.path() + suffix, "unreadable")
    assert_false(wired_owner(store, recovery=false).setup)
    @fs.write_text(store.path() + ".setup", "")
    assert_true(wired_owner(store, recovery=false).setup)
    @fs.write_text(store.path() + ".prev", defaults.encode())
    assert_true(wired_owner(store, recovery=false).setup)
    store.reset()
    radio.reset()
    assert_true(wired_owner(store, recovery=false).setup)
  }
}

///|
async test "setup survives expiry, interrupted first save and repair until a confirmed plan is durable" {
  let root = @fs.tmpdir(prefix="openlepus-setup")
  defer @fs.remove(root, recursive=true)
  let store = { ..wired_store, root, }
  let fresh = wired_owner(store, recovery=false)
  assert_true(fresh.setup)
  assert_false(wired_owner(store, recovery=true).setup)
  let good = @model.Settings::initial()
  let next = { ..good, lan: "10.42.0.2", }
  fresh.begin(next, uptime())
  assert_eq(
    fresh.advance(confirm=(_, _, _) => false, apply=_ => ()),
    Restore(good),
  )
  assert_true(fresh.setup)
  for fault in [StoreStep::Write, Sync] {
    store.reset()
    let failing = wired_owner(
      {
        ..store,
        inject: Some(step => if step == fault { fail("interrupted") }),
      },
      recovery=false,
    )
    failing.begin(next, uptime() + 30)
    assert_eq(failing.advance(confirm=(_, _, _) => true, apply=_ => ()), Keep)
    assert_true(failing.setup)
    let reboot = wired_owner(store, recovery=false)
    assert_true(reboot.setup)
    assert_eq(reboot.rollback(_ => ()), Restore(good))
    let repaired = wired_owner(store, recovery=false)
    assert_true(repaired.setup)
    // Keeping the defaults is also an explicit choice.
    repaired.begin(good, uptime() + 30)
    assert_eq(
      repaired.advance(confirm=(_, _, _) => true, apply=_ => ()),
      Persist(good),
    )
    assert_false(repaired.setup)
    assert_false(wired_owner(store, recovery=false).setup)
    assert_eq(@fs.readdir(root), ["settings"])
  }
  store.reset()
  assert_true(wired_owner(store, recovery=false).setup)
}

///|
async test "factory reset removes both interrupted records without touching unrelated files" {
  let root = @fs.tmpdir(prefix="openlepus-reset")
  defer @fs.remove(root, recursive=true)
  let wired = { ..wired_store, root, }
  let wireless = { ..wireless_store, root, }
  let identity = root + "/identity"
  @fs.write_text(identity, "test-device")
  for path in [wired.path(), wireless.path()] {
    for suffix in ["", ".prev", ".tmp", ".setup"] {
      @fs.write_text(path + suffix, "fragment")
    }
  }
  wired.reset()
  wireless.reset()
  assert_eq(@fs.readdir(root), ["identity"])
  assert_eq(@fs.read_text(identity), "test-device")
}

///|
async test "failed replacement preserves the deadline and cannot retry without a new confirmation" {
  let root = @fs.tmpdir(prefix="openlepus-pending")
  defer @fs.remove(root, recursive=true)
  let fault : Ref[StoreStep?] = Ref(Some(Rename))
  let store = {
    ..wired_store,
    root,
    inject: Some(step => if fault.val == Some(step) { fail("injected failure") }),
  }
  let previous = @model.Settings::initial()
  let next = { ..previous, lan: "10.42.0.2", }
  let owner = Persistence::new(store, previous, false)
  let deadline = uptime() + 30
  owner.begin(next, deadline)
  async fn tick(confirm : Bool) -> @service.Decision[@model.Settings] {
    owner.advance(confirm=(_, _, _) => confirm, apply=good => {
      assert_eq(good, previous)
    })
  }
  assert_eq(tick(true), Keep)
  assert_eq(owner.trial.status(), (next, deadline))
  assert_eq(owner.state, WriteFailed)
  assert_false(owner.can_apply())
  fault.val = None
  assert_eq(tick(false), Keep)
  assert_eq(owner.trial.status(), (next, deadline))
  assert_eq(tick(true), Persist(next))
  assert_eq(owner.trial.status(), (next, 0))
  assert_true(owner.can_apply())
  assert_eq(store.read(), (Some(next), false))
}

///|
async test "confirmation and rollback events track different operations and only report durable outcomes" {
  let root = @fs.tmpdir(prefix="journal-storage")
  defer @fs.remove(root, recursive=true)
  let failed : Ref[StoreStep?] = Ref(Some(Rename))
  let store = {
    ..wired_store,
    root,
    inject: Some(step => {
      if failed.val == Some(step) {
        fail("injected failure")
      }
    }),
  }
  let saved = @model.Settings::initial()
  let next = alternative_settings()
  let events : Array[(@model.EventKind, String?)] = []
  let owner = Persistence::new(store, saved, false, record=(kind, operation) => {
    events.push((kind, operation))
  })
  let activate = Some(@router.new_id())
  let first = Some(@router.new_id())
  let retry = Some(@router.new_id())
  owner.applying(activate)
  owner.begin(next, uptime() + 30)
  async fn save(id : String?) -> @service.Decision[@model.Settings] {
    owner.advance(
      confirm=(_, _, _) => {
        owner.confirmation = id
        true
      },
      apply=_ => fail("unexpected rollback"),
    )
  }
  assert_eq(save(first), Keep)
  assert_eq(owner.state, WriteFailed)
  assert_true(owner.trial is Pending(_, _, _, _))
  assert_eq(events, [
    (Applying, activate),
    (TrialActive, activate),
    (Saving, first),
    (SaveFailed, first),
  ])
  failed.val = Some(Sync)
  assert_eq(save(retry), Keep)
  assert_eq(owner.state, SyncPending)
  assert_eq(
    events[4:],
    [
      (@model.EventKind::Saving, retry),
      (@model.EventKind::DurabilityUnknown, retry),
    ][:],
  )
  failed.val = None
  owner.retry_at = 0L
  assert_eq(
    owner.advance(confirm=(_, _, _) => fail("replayed"), apply=_ => {
      fail("late rollback")
    }),
    Persist(next),
  )
  assert_eq(events.last(), Some((Confirmed, retry)))
  events.clear()
  owner.applying(activate)
  owner.begin(saved, uptime())
  failed.val = Some(Restore)
  assert_eq(owner.advance(confirm=(_, _, _) => false, apply=_ => ()), Keep)
  assert_eq(events, [
    (Applying, activate),
    (TrialActive, activate),
    (RollingBack, activate),
    (Failed, activate),
  ])
  owner.retry_at = 0L
  failed.val = None
  assert_eq(
    owner.advance(confirm=(_, _, _) => fail("replayed"), apply=_ => ()),
    Restore(next),
  )
  assert_eq(events.last(), Some((RolledBack, activate)))
}

///|
async test "confirmation completing at expiry is rejected and only rollback is retried" {
  let root = @fs.tmpdir(prefix="openlepus-rollback")
  defer @fs.remove(root, recursive=true)
  let good = @model.Settings::initial()
  let fault = Ref(true)
  let store = {
    ..wired_store,
    root,
    inject: Some(step => {
      if fault.val && step == Restore {
        fail("restoration unavailable")
      }
    }),
  }
  let events : Array[(@model.EventKind, String?)] = []
  let owner = Persistence::new(store, good, false, record=(kind, id) => {
    events.push((kind, id))
  })
  let activation = Some(@router.new_id())
  let confirmation = Some(@router.new_id())
  let candidate = alternative_settings()
  owner.applying(activation)
  owner.begin(candidate, 30)
  let mut now = 29
  let result = owner.advance(
    confirm=(value, deadline, id) => {
      assert_eq(value, candidate)
      assert_eq(Some(id), owner.trial.id())
      assert_eq(deadline, 30)
      owner.confirmation = confirmation
      now = deadline
      true
    },
    now=() => now,
    apply=_ => fail("restore fault ignored"),
  )
  assert_eq(result, Keep)
  assert_eq(events, [
    (Applying, activation),
    (TrialActive, activation),
    (Rejected, confirmation),
    (RollingBack, activation),
    (Failed, activation),
  ])
  assert_eq(store.read(), (None, false))
  assert_eq(owner.state, RestoreFailed)
  assert_false(owner.can_apply())
  assert_true(owner.retry_at > 0L)
  fault.val = false
  owner.retry_at = 0L
  assert_eq(
    owner.advance(confirm=(_, _, _) => fail("replayed confirmation"), apply=value => {
      assert_eq(value, good)
    }),
    Restore(good),
  )
  assert_eq(owner.state, Restored)
  assert_eq(events.last(), Some((RolledBack, activation)))
  assert_true(owner.can_apply())
  assert_eq(owner.trial.status(), (good, 0))
}

///|
async test "hardware DHCP defaults do not replace a confirmed static plan" {
  let root = @fs.tmpdir(prefix="hardware-default")
  defer @fs.remove(root, recursive=true)
  let store = { ..wired_store, root, }
  let defaults = { ..@model.Settings::initial(), wan_mode: Dhcp, }
  let fresh = wired_owner(store, recovery=false, defaults~)
  assert_eq(fresh.trial.status(), (defaults, 0))
  let saved = alternative_settings()
  @fs.write_text(store.path(), saved.encode())
  let restored = wired_owner(store, recovery=false, defaults~)
  assert_eq(restored.trial.status(), (saved, 0))
}

///|
async test "a confirmed reset retires lease authority and preserves identity across interrupted cleanup" {
  let root = @fs.tmpdir(prefix="openlepus-reset")
  defer @fs.remove(root, recursive=true)
  let marker = root + "/reset"
  let files = [
    "settings", "settings.setup", "wireless.prev", ".dhcp-lan.v1.init", "dhcp-lan.v1",
    "dhcp-lan.v1.tmp", "dhcp-lan.v1.initialized", ".dhcp-radio.v1.init", "dhcp-radio.v1",
    "dhcp-radio.v1.tmp", "dhcp-radio.v1.initialized",
  ]
  let retained = [
    "identity", "identity.tmp", "calibration", "dhcp-lan.v2", "dhcp-radio.v1.other",
  ]
  for name in retained {
    @fs.write_text(root + "/" + name, "preserved")
  }
  for cut in 0..<=files.length() {
    for name in files[cut:] {
      @fs.write_text(root + "/" + name, "old")
    }
    @fs.write_text(marker, "yes")
    assert_true(finish_reset(root))
    assert_false(finish_reset(root))
    assert_eq(@fs.readdir(root).length(), retained.length())
    for name in retained {
      assert_eq(@fs.read_text(root + "/" + name), "preserved")
    }
  }
}

///|
async test "malformed or indirect reset intent cannot erase settings" {
  let root = @fs.tmpdir(prefix="openlepus-reset")
  defer @fs.remove(root, recursive=true)
  let marker = root + "/reset"
  @fs.write_text(root + "/settings", "retained")
  @fs.write_text(root + "/reset.tmp", "yes")
  assert_false(finish_reset(root))
  for text in ["", "ye", "bad", "yes!"] {
    @fs.write_text(marker, text)
    assert_true((Some(finish_reset(root)) catch { _ => None }) is None)
  }
  @fs.remove(marker)
  @fs.symlink(target=root + "/reset.tmp", marker)
  assert_true((Some(finish_reset(root)) catch { _ => None }) is None)
  assert_eq(@fs.read_text(root + "/settings"), "retained")
}
