///|
async test "a stopped writer leaves a stale window only for the current boot" {
  let root = @fs.tmpdir(prefix="journal-boot")
  defer @fs.remove(root, recursive=true)
  assert_eq(read_at(root, Network, Some(ID)), None)
  let network = Writer(Network)
  network.record(Wired, TrialActive)
  let initial = network.snapshot(ID, uuid(), 30UL, 120UL)
  let first = publish(root, initial)
  assert_eq(read_at(root, Network, Some(ID)), Some(initial))
  assert_eq(read_at(root, Manager, Some(ID)), None)
  first.close()
  assert_eq(read_at(root, Network, Some(ID)), Some({ ..initial, stale: true, }))
  try read_at(root, Network, Some(uuid())) catch {
    _ => ()
  } noraise {
    _ => fail("read a different boot")
  }
  let next = Writer(Network).snapshot(ID, uuid(), 31UL, 121UL)
  assert_true(next.generation != initial.generation && next.entries.is_empty())
  let second = publish(root, next)
  defer second.close()
  assert_eq(read_at(root, Network, Some(ID)), Some(next))
}

///|
async test "a missing or malformed PID 1 session disables publication and reads" {
  let root = @fs.tmpdir(prefix="journal-unavailable")
  defer @fs.remove(root, recursive=true)
  for boot in [None, Some(""), Some("invalid-" + ID)] {
    let log = Writer(Manager)
    log.record(Update, Checking)
    @async.with_timeout(1000, () => log.serve_at(root, boot))
    assert_eq(log.failures(), 1)
    assert_eq(@fs.readdir(root), [])
  }
  let file = publish(root, Writer(Manager).snapshot(ID, uuid(), 30UL, 120UL))
  defer file.close()
  assert_eq(read_at(root, Manager, None), None)
  assert_eq(read_at(root, Manager, Some("bad")), None)
}

///|
async test "failed publication preserves the last window and retries the latest state without a reader" {
  let root = @fs.tmpdir(prefix="journal-repair")
  defer @fs.remove(root, recursive=true)
  let log = Writer(Network)
  let dirty : @async.Queue[Unit] = @async.Queue(kind=DiscardLatest(1))
  let ready = @async.Semaphore(1, initial_value=0)
  let saved : Ref[@model.JournalWindow?] = Ref(None)
  @async.with_timeout(6000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => {
        watch_at(root, () => ignore(try! dirty.try_put(())), () => {
          ready.release()
        })
      })
      ready.acquire()
      group.spawn_bg(no_wait=true, () => log.serve_at(root, Some(ID)))
      dirty.get()
      let initial = read_at(root, Network, Some(ID)).unwrap()
      assert_false(initial.stale)
      assert_eq(initial.entries, [])
      let tmp = path(root, Network) + ".tmp"
      @fs.mkdir(tmp)
      @fs.write_text(tmp + "/blocked", "")
      log.record(Service(LanDhcpDns), Missing)
      while log.failures() == 0 {
        @async.sleep(5)
      }
      assert_eq(
        read_at(root, Network, Some(ID)),
        Some({ ..initial, stale: true, }),
      )
      log.record(Service(LanDhcpDns), Repairing)
      log.record(Service(LanDhcpDns), Recovered)
      log.record(Wireless, Applying, operation=Some("private-setting"))
      @fs.remove(tmp, recursive=true)
      for ;; {
        dirty.get()
        if read_at(root, Network, Some(ID)) is Some(window) &&
          window.failures > 0 {
          assert_eq(window.generation, initial.generation)
          assert_eq(window.entries.map(row => row.kind), [
            Missing,
            Repairing,
            Recovered,
          ])
          assert_eq(window.dropped, 1)
          assert_false(window.stale)
          saved.val = Some(window)
          break
        }
      }
    })
  })
  assert_eq(
    read_at(root, Network, Some(ID)),
    Some({ ..saved.val.unwrap(), stale: true, }),
  )
  assert_false(@fs.read_text(path(root, Network)).contains("private-setting"))
  assert_false(@fs.exists(path(root, Network) + ".tmp"))
}

///|
async fn latest(
  root : String,
  writer : @model.JournalWriter,
) -> @model.JournalWindow {
  for ;; {
    if read_at(root, writer, Some(ID)) is Some(window) && !window.stale {
      return window
    }
    @async.sleep(10)
  }
}

///|
async test "idle validation keeps the locked inode until the window is lost" {
  let root = @fs.tmpdir(prefix="journal-idle")
  defer @fs.remove(root, recursive=true)
  let writer = Writer(Network)
  let publication : Publication = {
    root,
    boot: ID,
    generation: None,
    current: None,
  }
  defer publication.close()
  assert_true(publication.refresh(writer, changed=true))
  let target = path(root, Network)
  let original = @fs.open(target, mode=ReadOnly)
  defer original.close()
  assert_false(publication.refresh(writer, changed=false))
  assert_false(original.try_lock(Shared))
  @fs.remove(target)
  assert_true(publication.refresh(writer, changed=false))
  assert_true(original.try_lock(Shared))
  assert_true(read_at(root, Network, Some(ID)) is Some({ stale: false, .. }))
}

///|
async test "idle writers restore the same sessions and sequences after losing the directory" {
  let root = @fs.tmpdir(prefix="journal-reset")
  defer @fs.remove(root, recursive=true)
  let network = Writer(Network)
  network.record(Service(LanDhcpDns), Missing)
  network.record(Service(LanDhcpDns), Missing)
  @async.with_timeout(7000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => {
        network.serve_at(root, Some(ID), check_ms=100)
      })
      let initial = latest(root, Network)
      assert_true(initial.entries is [{ count: 2, .. }])
      @fs.remove(root, recursive=true)
      let manager = Writer(Manager)
      group.spawn_bg(no_wait=true, () => {
        manager.serve_at(root, Some(ID), check_ms=100)
      })
      let other = latest(root, Manager)
      let active = latest(root, Network)
      assert_eq(active.boot, other.boot)
      assert_true(active.generation != other.generation)
      assert_eq(active.generation, initial.generation)
      assert_eq(active.entries, initial.entries)
      assert_eq(active.dropped, 0)
      assert_eq(@fs.readdir(root, sort=true), ["manager", "network"])
    })
  })
}

///|
async test "the surviving writer rejects a substituted directory and retries without new input" {
  let base = @fs.tmpdir(prefix="journal-path")
  defer @fs.remove(base, recursive=true)
  let root = base + "/journal"
  let other = base + "/other"
  let log = Writer(Network)
  @async.with_timeout(6000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => {
        log.serve_at(root, Some(ID), check_ms=100)
      })
      let first = latest(root, Network)
      @fs.mkdir(other)
      @fs.write_text(other + "/network.tmp", "unrelated")
      @fs.rename(root, base + "/saved")
      @fs.symlink(target=other, root)
      while log.failures() == 0 {
        @async.sleep(10)
      }
      assert_eq(@fs.read_text(other + "/network.tmp"), "unrelated")
      assert_false(@fs.exists(other + "/network"))
      @fs.remove(root)
      @fs.rename(base + "/saved", root)
      let next = latest(root, Network)
      assert_eq(next.generation, first.generation)
      assert_eq(next.boot, first.boot)
      assert_true(next.failures > 0)
    })
  })
}

///|
async test "a malformed, oversized or mismatched window is never trusted" {
  let root = @fs.tmpdir(prefix="journal-reader")
  defer @fs.remove(root, recursive=true)
  let window = Writer(Network).snapshot(ID, uuid(), 10UL, 100UL)
  for
    text in [
      "{",
      "x".repeat(MAX_BYTES + 1),
      @json.to_json({ ..window, writer: Manager, }).stringify(),
      @json.to_json({ ..window, dropped: -1, }).stringify(),
    ] {
    @fs.write_text(path(root, Network), text, permission=0o600)
    try read_at(root, Network, Some(ID)) catch {
      _ => ()
    } noraise {
      _ => fail("invalid publication was accepted")
    }
  }
}
