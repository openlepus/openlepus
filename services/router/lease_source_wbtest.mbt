///|
const PEER = "123 02:00:00:00:00:ab 10.42.0.100 peer"

///|
async test "lease generations follow the LAN DHCP owner across provider profiles" {
  let owner = owner_of(@fs.read_text("/proc/self/stat")).unwrap()
  for
    (profile, pidfile, native) in [
      (None, "dns.pid", false),
      (Some("combined"), "dns.pid", false),
      (Some("split"), "dhcp.pid", false),
      (Some("dhcp"), "dhcp.pid", true),
      (Some("dns"), "dhcp.pid", false),
      (Some("native"), "dhcp.pid", true),
    ] {
    let root = @fs.tmpdir(prefix="lease-owner")
    defer @fs.remove(root, recursive=true)
    let state = State(root, profile~)
    let source = state.leases
    // A complete PID prefix cannot authorize a truncated record.
    replace(root + "/" + pidfile, owner.pid.to_string() + " ".repeat(32))
    assert_true(state.lease_owner() is None)
    let other = if pidfile == "dns.pid" { "dhcp.pid" } else { "dns.pid" }
    assert_true(source.affects(Remove(pidfile)))
    assert_false(source.affects(Rename(old=other + ".tmp", new=other)))
    assert_eq(source.affects(Modify("dhcp.storage")), native)
    source.listening(true)
    replace(root + "/" + pidfile, owner.pid.to_string())
    replace(state.path(LeaseStorage), "ready\n")
    let table = if native {
      "#pool 0 1 0 0 3 4\n" + PEER + " * * 20\n"
    } else {
      PEER + " *\n"
    }
    replace(state.path(Leases), table)
    let first = state.current_leases(10UL)
    assert_true(first.owner == Some(owner))
    assert_eq(first.storage, if native { Some(Ready) } else { None })
    if !native {
      @fs.remove(state.path(LeaseStorage))
    }
    replace(root + "/" + other, owner.pid.to_string())
    assert_eq(state.current_leases(11UL).revision, first.revision)
    // Even without a hint the surviving pidfile cannot own this table.
    @fs.remove(root + "/" + pidfile)
    let next = state.current_leases(12UL)
    assert_true(next.owner is None)
    assert_true(next.instance.epoch > first.instance.epoch)
    assert_eq(next.rows[0].lease, first.rows[0].lease)
  }
}

///|
async test "one lease watcher coalesces atomic replacements and in-place rewrites without reading for idle dashboards" {
  let root = @fs.tmpdir(prefix="manager-leases")
  defer @fs.remove(root, recursive=true)
  let state = State(root, profile=Some("dhcp"))
  let path = state.path(Leases)
  let source = state.leases
  assert_false(source.affects(Modify("network-progress")))
  assert_false(source.affects(Create("trial")))
  assert_false(source.affects(Modify("wlan.leases")))
  assert_true(source.affects(Rename(old="leases", new="hidden")))
  assert_true(source.affects(Rename(old="leases.tmp", new="leases")))
  assert_true(
    source.affects(Rename(old="dhcp.storage.tmp", new="dhcp.storage")),
  )
  @async.with_timeout(4000, () => {
    @async.with_task_group(group => {
      // The watcher may run before the asynchronous write returns.
      let changed : @async.Queue[Unit] = @async.Queue(kind=DiscardLatest(1))
      group.spawn_bg(no_wait=true, () => {
        state.watch(() => ignore(try! changed.try_put(())))
      })
      while !source.watching {
        @async.sleep(1)
      }
      replace(path, PEER + " *\n")
      changed.get()
      assert_true(source.current is None)
      let first = state.current_leases(10UL)
      assert_eq(first.instance.subnet, @service.Lan)
      assert_eq(first.instance.role, @service.Dhcp)
      assert_eq(first.rows[0].lease.name, "peer")
      for _ in 0..<100 {
        assert_eq(state.current_leases(11UL).revision, first.revision)
      }
      @fs.write_text(path, "")
      changed.get()
      assert_true(state.lease_table(now=11UL) is ([], Some(_), None))
      let native = PEER +
        " 0102 70656572 20\n#held 10.42.0.101 11\n#pool 0 1 0 1 2 4\n"
      replace(path, native)
      changed.get()
      let current = state.current_leases(11UL)
      assert_eq(current.instance, first.instance)
      assert_true(current.revision > first.revision)
      assert_eq(current.rows.length(), 1)
      assert_eq(current.rows[0].lease, first.rows[0].lease)
      replace(state.path(LeaseStorage), "readonly\n")
      changed.get()
      let restored = state.current_leases(11UL)
      assert_true(restored.revision > current.revision)
      assert_eq(restored.storage, Some(ReadOnly))
      assert_eq(restored.pool, current.pool)
      // A new manager takes just the current value without replaying events.
      assert_eq(
        State(root).current_leases(11UL).rows[0].lease,
        first.rows[0].lease,
      )
      let owner = owner_of(@fs.read_text("/proc/self/stat")).unwrap()
      replace(root + "/" + source.pidfile, owner.pid.to_string())
      changed.get()
      let replaced = state.current_leases(11UL)
      assert_true(replaced.owner == Some(owner))
      assert_true(replaced.instance.epoch > current.instance.epoch)
      @fs.remove(path)
      changed.get()
      assert_eq(state.lease_table(now=11UL), ([], None, None))
    })
  })
  assert_false(source.watching)
}

///|
async test "a superseded worker or duplicate read cannot replace the accepted lease snapshot" {
  let root = @fs.tmpdir(prefix="late-leases")
  defer @fs.remove(root, recursive=true)
  let state = State(root)
  let source = state.leases
  replace(state.path(Leases), "")
  let stamp = state.lease_stamp()
  let owner : Owner = { pid: 42, started: 10UL, }
  let rows = parse_leases(["#pool 0 1 0 0 3 4", PEER + " *"])
  let first = source
    .accept(source.revision, stamp, Some(owner), 10UL, rows, Some(Ready))
    .unwrap()
  let pending = source.revision
  source.invalidate()
  let next = Some({ ..owner, started: 12UL, })
  let token = source.revision
  let free = parse_leases(["#pool 0 0 0 0 4 4"])
  let latest = source
    .accept(token, stamp, next, 12UL, free, Some(ReadOnly))
    .unwrap()
  assert_true(latest.instance.epoch > first.instance.epoch)
  for stale in [token, pending] {
    assert_true(
      source.accept(stale, stamp, Some(owner), 11UL, rows, Some(Ready)) is None,
    )
  }
  let retained = source.current.unwrap()
  assert_eq(retained.instance, latest.instance)
  assert_eq(retained.at, 12UL)
  assert_true(retained.rows.is_empty())
  assert_eq(retained.pool, free.1)
  assert_eq(retained.storage, Some(ReadOnly))
}

///|
async test "missing hints fall back to metadata, a bounded full read and polling if the watcher fails" {
  let root = @fs.tmpdir(prefix="missed-leases")
  defer @fs.remove(root, recursive=true)
  let state = State(root)
  let source = state.leases
  source.listening(true)
  let path = state.path(Leases)
  replace(path, PEER + " *\n")
  let first = state.current_leases(15UL)
  assert_eq(state.current_leases(16UL).revision, first.revision)
  replace(path, "")
  // Simulate two writes with indistinguishable metadata on a coarse clock.
  source.current = Some({ ..first, stamp: state.lease_stamp(), })
  assert_true(state.current_leases(20UL).rows.is_empty())
  // A change in the worker marker also reconciles a lost table notification.
  replace(path, PEER + " *\n")
  replace(root + "/" + source.pidfile, "bad")
  let restored = state.current_leases(21UL)
  assert_eq(restored.rows.length(), 1)
  assert_true(restored.instance.epoch > first.instance.epoch)
  replace(path, "incomplete")
  source.invalidate()
  assert_eq(state.lease_table(now=21UL), ([], None, None))
  source.listening(false)
  replace(path, "")
  let a = state.current_leases(22UL)
  let b = state.current_leases(22UL)
  assert_true(b.revision > a.revision)
  assert_true(b.rows.is_empty())
  // A linked table cannot act as a local runtime record.
  @fs.rename(path, path + ".old")
  @fs.symlink(path, target=path + ".old")
  assert_eq(state.lease_table(now=23UL), ([], None, None))
}

///|
test "a pool summary does not create clients and a native deadline cannot be revived by a wall clock change" {
  let row = parse_leases([PEER + " 0102 70656572 20"]).0[0]
  assert_eq(row.at(19UL, 300UL).lifetime(Some(300UL)), Remaining(1UL))
  assert_eq(row.at(20UL, 100UL).lifetime(Some(100UL)), Expired)
  assert_eq(row.at(21UL, 10UL).lifetime(Some(10UL)), Expired)
  let dnsmasq = parse_leases([PEER + " *"]).0[0]
  assert_eq(dnsmasq.at(30UL, 122UL).lifetime(Some(122UL)), Remaining(1UL))
  assert_eq(dnsmasq.at(31UL, 123UL).lifetime(Some(123UL)), Expired)
  let settings = @model.Settings::initial()
  let summary = "#pool 1 1 1 1 10 14"
  assert_false(conflicts(settings, [summary], 1UL, 10UL))
  assert_true(conflicts(settings, [summary, "#held 10.42.0.1 5"], 1UL, 10UL))
  for bad in ["#pool 0", "#pool 1 1 1 ? 10 14"] {
    try conflicts(settings, [bad], 1UL, 10UL) catch {
      _ => ()
    } noraise {
      _ => fail("malformed pool metadata was treated as a lease")
    }
  }
}

///|
async test "lease rows and pool counts share a revision even when only one changes" {
  let root = @fs.tmpdir(prefix="lease-pool")
  defer @fs.remove(root, recursive=true)
  let state = State(root, profile=Some("native"))
  let source = state.leases
  source.listening(true)
  let path = state.path(Leases)
  let first = "#pool 0 1 0 0 3 4\n"
  let second = "#pool 1 1 0 0 2 4\n"
  let binding = PEER + " * * 20\n"
  replace(state.path(LeaseStorage), "ready\n")
  replace(path, first + binding)
  let original = state.current_leases(16UL)
  for now in [17UL, 18UL, 19UL, 20UL] {
    let (rows, epoch, status) = state.lease_snapshot(now, wall=103UL + now)
    assert_eq(epoch, Some(103UL + now))
    assert_eq(rows[0].expires, "123")
    assert_eq(status.unwrap().pool, original.pool)
    assert_eq(source.current.unwrap().revision, original.revision)
    assert_eq(
      rows[0].lifetime(epoch),
      if now == 20UL {
        Expired
      } else {
        Remaining(20UL - now)
      },
    )
  }
  // A changed count alone must not invent or renew a client.
  replace(path, second + binding)
  source.invalidate()
  let (rows, epoch, changed) = state.lease_snapshot(20UL)
  assert_eq(rows[0].lifetime(epoch), Expired)
  assert_true(
    changed is Some({ pool: Some({ offered: 1, available: 2, .. }), .. }),
  )
  let revision = source.current.unwrap().revision
  // Conversely a replacement client with an equal aggregate is still news.
  replace(path, second + "456 02:00:00:00:00:ac 10.42.0.101 other * * 30\n")
  source.invalidate()
  let (next, _, same) = state.lease_snapshot(20UL)
  assert_eq(same, changed)
  assert_true(next is [{ name: "other", .. }])
  assert_true(source.current.unwrap().revision > revision)
  assert_eq(source.current.unwrap().instance, original.instance)
}

///|
async test "unavailable storage cannot label an old pool or lease as current" {
  let root = @fs.tmpdir(prefix="lease-status")
  defer @fs.remove(root, recursive=true)
  let state = State(root, profile=Some("native"))
  let source = state.leases
  source.listening(true)
  let path = state.path(Leases)
  let storage = state.path(LeaseStorage)
  let valid = "#pool 0 1 0 0 3 4\n" + PEER + " * * 20\n"
  replace(storage, "ready\n")
  replace(path, valid)
  let first = state.current_leases(10UL)
  // A missing file must invalidate the cached status without a hint.
  @fs.remove(storage)
  assert_eq(
    state.lease_snapshot(11UL),
    ([], None, Some({ storage: Invalid, pool: None, })),
  )
  for
    (label, expected) in [
      ("unknown", @model.LeaseStorage::Invalid),
      ("failed", Failed),
      ("loading", Loading),
    ] {
    replace(storage, label + "\n")
    for contents in [valid, "#invalid\n"] {
      replace(path, contents)
      source.invalidate()
      assert_eq(
        state.lease_snapshot(12UL),
        ([], None, Some({ storage: expected, pool: None, })),
      )
      assert_true(source.current is None)
    }
  }
  replace(storage, "ready\n")
  assert_eq(
    state.lease_snapshot(12UL),
    ([], None, Some({ storage: Invalid, pool: None, })),
  )
  replace(path, valid)
  let (rows, _, status) = state.lease_snapshot(13UL)
  assert_true(rows is [{ name: "peer", .. }])
  assert_eq(status, Some({ storage: Ready, pool: first.pool, }))
  assert_true(source.current.unwrap().instance.epoch > first.instance.epoch)
  let fallback = State(root, profile=Some("dns"))
  replace(path, PEER + " *\n")
  assert_true(fallback.lease_snapshot(14UL) is ([_], Some(_), None))
}
