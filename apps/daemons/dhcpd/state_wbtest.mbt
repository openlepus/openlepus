///|
fn test_pool() -> @dhcp.Pool raise {
  let (owner, dev, pool) = config([
    "lepus-dhcpd", "--pid-file=/run/dhcp.pid", "eth1", "10.42.0.1", "255.255.255.0",
    "10.42.0.100", "10.42.0.103",
  ])
  assert_eq(dev, "eth1")
  assert_true(owner.scope == Lan)
  assert_eq(pool.network.dns, pool.network.server_id)
  assert_eq(pool.network.router, pool.network.server_id)
  pool
}

///|
fn test_volume(root : String) -> Volume {
  {
    owner: lan,
    root,
    boot: b"\x11\x22\x33\x44\x55\x66\x47\x88\x99\xaa\xbb\xcc\xdd\xee\xff\x00",
    writable: true,
  }
}

///|
async fn restart(
  volume : Volume,
  pool : @dhcp.Pool,
  now : UInt64,
) -> @dhcp.Engine {
  guard volume.recover(pool, now) is Ready(engine) else {
    fail("expected writable LAN")
  }
  engine
}

///|
async test "an occupied final candidate is durable, a retired observation cannot follow it" {
  let root = @fs.tmpdir(prefix="arp-recovery")
  defer @fs.remove(root, recursive=true)
  let volume = test_volume(root)
  let pool = test_pool()
  let single = { ..pool, last: pool.first, }
  let engine = restart(volume, single, 10UL)
  let empty = engine.snapshot().unwrap()
  guard engine.begin(10UL, discover()) is Check(probe) else {
    fail("expected check")
  }
  assert_true(probe.finish(11UL, Occupied) is Done(None))
  let conflict = engine.snapshot().unwrap()
  assert_true(volume.checkpoint(root, empty, conflict, 11UL))
  assert_eq(
    @fs.read_text(root + "/leases"),
    "#pool 0 0 1 0 0 1\n#declined 10.42.0.100 611\n",
  )
  engine.stop()
  let second = restart(volume, single, 12UL)
  assert_true(second.begin(611UL, discover()) is Done(None))
  guard second.begin(612UL, discover()) is Check(retired) else {
    fail("expected reuse")
  }
  second.stop()
  let third = restart(volume, single, 612UL)
  guard third.begin(612UL, discover()) is Check(active) else {
    fail("expected a fresh check")
  }
  assert_true(retired.finish(612UL, Occupied) is Done(None))
  assert_true(retired.finish(612UL, Silent) is Done(None))
  assert_true(active.finish(612UL, Silent) is Done(Some(_)))
  assert_eq(third.snapshot().unwrap().conflicts, [])
  assert_eq(third.snapshot().unwrap().counts.offered, 1)
}

///|
async test "worker replacement retains opaque identities and quarantines without volatile state" {
  let root = @fs.tmpdir(prefix="worker-replace")
  defer @fs.remove(root, recursive=true)
  let path = root + "/leases"
  let pool = test_pool()
  let disk = test_volume(root)
  let engine = restart(disk, pool, 10UL)
  let empty = engine.snapshot().unwrap()
  let id = b"\xff\x01\x00\x02"
  let peer : @dhcp.Request = {
    kind: Discover,
    chaddr: b"\x02\x00\x00\x00\x00\xab",
    client_id: Some(id),
    xid: 22U,
    ciaddr: 0U,
    broadcast: false,
    server_id: None,
    requested: None,
    hostname: Some(b"peer\n\xff"),
    lease_seconds: Some(30U),
    parameters: None,
  }
  let scratch = root + "/" + ARCHIVE + ".tmp"
  @fs.write_text(scratch, "untouched")
  let offer = engine.receive(10UL, peer).unwrap()
  let offered = engine.snapshot().unwrap()
  assert_true(disk.checkpoint(root, empty, offered, 10UL))
  assert_eq(@fs.read_text(path), "#pool 1 0 0 0 3 4\n")
  assert_eq(@fs.read_text(scratch), "untouched")
  let select = {
    ..peer,
    kind: Request,
    server_id: Some(pool.network.server_id),
    requested: Some(offer.yiaddr),
  }
  assert_eq(engine.receive(10UL, select).unwrap().kind, Ack)
  let other = { ..peer, client_id: None, xid: 23U, }
  let second = engine.receive(11UL, other).unwrap()
  ignore(
    engine.receive(11UL, {
      ..other,
      kind: Decline,
      server_id: select.server_id,
      lease_seconds: None,
      requested: Some(second.yiaddr),
    }),
  )
  let current = engine.snapshot().unwrap()
  assert_eq(current.counts.bound, 1)
  assert_eq(current.counts.declined, 1)
  let body = table(current, 11UL, 100UL)
  assert_true(
    body.has_prefix(
      "#pool 0 1 1 0 2 4\n129 02:00:00:00:00:ab 10.42.0.100 * * * 40\n",
    ),
  )
  assert_true(disk.checkpoint(root, offered, current, 11UL))
  assert_false(@fs.exists(scratch))
  // A partial stage or damaged volatile table is never the next owner's input.
  @fs.write_text(root + "/" + ARCHIVE + ".tmp", "incomplete")
  @fs.write_text(path, "broken")
  engine.stop()
  let replacement = restart(disk, pool, 12UL)
  let next = replacement.snapshot().unwrap()
  assert_eq(next.leases, current.leases)
  assert_eq(next.conflicts, current.conflicts)
  assert_eq(next.counts.available, 2)
  ignore(replacement.tick(40UL))
  assert_eq(replacement.snapshot().unwrap().counts.bound, 1)
  assert_true(replacement.tick(41UL))
  let quarantined = replacement.snapshot().unwrap()
  assert_true(disk.checkpoint(root, next, quarantined, 41UL))
  assert_eq(
    @fs.read_text(path),
    "#pool 0 0 1 0 3 4\n#declined 10.42.0.101 611\n",
  )
  ignore(replacement.tick(611UL))
  assert_eq(replacement.snapshot().unwrap().counts.declined, 1)
  assert_true(replacement.tick(612UL))
  assert_true(
    disk.checkpoint(root, quarantined, replacement.snapshot().unwrap(), 612UL),
  )
  assert_eq(@fs.read_text(path), "#pool 0 0 0 0 4 4\n")
}

///|
async test "a move preserves the old deadline through rollback and a worker restart" {
  let root = @fs.tmpdir(prefix="worker-move")
  defer @fs.remove(root, recursive=true)
  let path = root + "/leases"
  let pool = test_pool()
  let disk = test_volume(root)
  let original = restart(disk, pool, 10UL)
  let previous = {
    ..original.snapshot().unwrap(),
    leases: [
      {
        address: pool.first,
        chaddr: b"\x02\x00\x00\x00\x00\xab",
        client_id: Some(b"\x01\x02"),
        hostname: Some(b"peer"),
        expires_at: 1210UL,
      },
    ],
  }
  disk.commit(previous, 10UL)
  original.stop()
  let trial = { ..pool, first: pool.first + 1U, }
  let owner = restart(disk, trial, 10UL)
  let peer : @dhcp.Request = {
    kind: Discover,
    chaddr: b"\x02\x00\x00\x00\x00\xab",
    client_id: Some(b"\x01\x02"),
    xid: 22U,
    ciaddr: 0U,
    broadcast: false,
    server_id: None,
    requested: None,
    hostname: Some(b"peer"),
    lease_seconds: None,
    parameters: None,
  }
  let offer = owner.receive(10UL, peer).unwrap()
  assert_eq(offer.yiaddr, trial.first)
  let request = {
    ..peer,
    kind: Request,
    server_id: Some(pool.network.server_id),
    requested: Some(offer.yiaddr),
  }
  assert_eq(owner.receive(10UL, request).unwrap().kind, Ack)
  let moved = owner.snapshot().unwrap()
  assert_eq(moved.leases.length(), 1)
  assert_eq(moved.leases[0].address, trial.first)
  assert_eq(moved.holds, [{ address: pool.first, expires_at: 1210UL, }])
  assert_eq(moved.conflicts, [])
  assert_true(disk.checkpoint(root, previous, moved, 10UL))
  assert_true(@fs.read_text(path).has_suffix("\n#held 10.42.0.100 1210\n"))
  owner.stop()
  // Restore the original range where the previous address is allocatable.
  let restart = restart(disk, pool, 20UL)
  let restored = restart.snapshot().unwrap()
  assert_eq(restored.holds, moved.holds)
  assert_eq(restored.counts.bound, 1)
  assert_eq(restored.counts.available, 2)
  assert_false(table_changed(moved, restored))
  let rival = { ..peer, client_id: None, requested: Some(pool.first), }
  assert_eq(restart.receive(1210UL, rival).unwrap().yiaddr, pool.first + 2U)
  assert_true(restart.tick(1211UL))
  let freed = restart.snapshot().unwrap()
  assert_eq(freed.leases, restored.leases)
  assert_eq(freed.conflicts, restored.conflicts)
  assert_eq(freed.holds, [])
  assert_true(table_changed(restored, freed))
  assert_true(disk.checkpoint(root, restored, freed, 1211UL))
  assert_false(@fs.read_text(path).contains("#held"))
  restart.stop()
  guard disk.recover(pool, 1212UL) is Ready(next) else {
    fail("expected restart")
  }
  assert_eq(next.receive(1212UL, rival).unwrap().yiaddr, pool.first)
}

///|
test "invalid ports and addresses fail before serving" {
  for input in ["", "0", "10.42.0.256", "10.42.00.1", "10.42.0.1 "] {
    assert_true(
      try {
        ignore(ipv4(input))
        false
      } catch {
        _ => true
      },
    )
  }
  assert_true(
    try {
      ignore(config(["worker", "eth2"]))
      false
    } catch {
      _ => true
    },
  )
}
