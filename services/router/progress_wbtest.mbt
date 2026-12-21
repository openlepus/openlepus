///|
test "only a recent checkpoint by the same process establishes control" {
  let owner : Owner = { pid: 22, started: 71UL, }
  let progress : Progress = { owner, at: 40UL, }
  assert_eq(progress.state(Some(owner), 39UL), None)
  assert_eq(progress.state(Some(owner), 40UL), Some(Current))
  assert_eq(progress.state(Some(owner), 49UL), Some(Current))
  assert_eq(progress.state(Some(owner), 50UL), Some(Stale))
  assert_eq(progress.state(Some(owner), 1000UL), Some(Stale))
  assert_eq(progress.state(None, 40UL), Some(Stale))
  assert_eq(
    progress.state(Some({ ..owner, started: 72UL, }), 40UL),
    Some(Stale),
  )
  assert_eq(progress.state(Some({ ..owner, pid: 23, }), 40UL), Some(Stale))
}

///|
test "stat parsing tolerates a closing parenthesis in the name and rejects exited owners" {
  let fields = "1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 765 20"
  let owner : Owner = { pid: 23, started: 765UL, }
  assert_true(owner_of("23 (a) b) S " + fields) == Some(owner))
  for
    stat in ["", "12 (lab) S 1", "1 (init) S " + fields, "23 (lab) Z " + fields] {
    assert_true(owner_of(stat) is None)
  }
}

///|
async test "progress survives a manager restart and cannot create a network event storm" {
  let root = @fs.tmpdir(prefix="openlepus-progress")
  defer @fs.remove(root, recursive=true)
  let owner = State(root)
  let manager = State(root)
  let watcher = manager.watcher()
  defer watcher.close()
  let now = @metrics.uptime_seconds()
  owner.checkpoint(now)
  owner.checkpoint(now)
  assert_eq(manager.controller(), Some(Current))
  assert_true(@async.with_timeout_opt(100, () => watcher.wait_any()) is None)
  let restarted = State(root)
  assert_eq(restarted.controller(), Some(Current))
}

///|
async test "unverifiable and expired evidence never enters the write closure" {
  let root = @fs.tmpdir(prefix="openlepus-authority")
  defer @fs.remove(root, recursive=true)
  let state = State(root)
  let inbox = { ..wired, path: root + "/request", }
  async fn submit() -> Outcome {
    state.with_change(Outcome::Busy, unavailable=ControllerUnavailable, () => {
      inbox.submit(@model.Settings::initial(), "test")
      Saving
    })
  }
  assert_eq(submit(), ControllerUnavailable)
  for
    data in [
      "{}", "bad", "{\"owner\":{\"pid\":1,\"started\":\"1\"},\"at\":\"1\"}",
    ] {
    replace_report(state.path(Progress), data)
    assert_eq(state.controller(), None)
    assert_eq(submit(), ControllerUnavailable)
  }
  let now = @metrics.uptime_seconds()
  if now >= @service.CONTROL_TIMEOUT_SECONDS {
    state.checkpoint(now - @service.CONTROL_TIMEOUT_SECONDS)
    assert_eq(state.controller(), Some(Stale))
    assert_eq(submit(), ControllerUnavailable)
  }
  assert_false(inbox.pending())
  state.checkpoint(now)
  assert_eq(submit(), Saving)
  assert_true(inbox.pending())
}
