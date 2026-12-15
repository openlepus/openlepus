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
async test "factory reset removes both interrupted records without touching unrelated files" {
  let root = @fs.tmpdir(prefix="openlepus-reset")
  defer @fs.remove(root, recursive=true)
  let wired = { ..wired_store, root, }
  let wireless = { ..wireless_store, root, }
  let identity = root + "/identity"
  @fs.write_text(identity, "test-device")
  for path in [wired.path(), wireless.path()] {
    for suffix in ["", ".prev", ".tmp"] {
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
async test "the owner reports rollback failure and retries only the restoration" {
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
  let owner = Persistence::new(store, good, false)
  owner.begin({ ..good, allow_http: false, }, uptime())
  assert_eq(owner.advance(confirm=(_, _, _) => true, apply=_ => ()), Keep)
  assert_eq(owner.state, RestoreFailed)
  assert_false(owner.can_apply())
  assert_true(owner.retry_at > 0L)
  fault.val = false
  owner.retry_at = 0L
  assert_eq(
    owner.advance(confirm=(_, _, _) => fail("replayed confirmation"), apply=_ => {
      ()
    }),
    Restore(good),
  )
  assert_eq(owner.state, Restored)
  assert_true(owner.can_apply())
  assert_eq(owner.trial.status(), (good, 0))
}
