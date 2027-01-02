///|
/// Check the LAN archive and its marker across restart.
const ARCHIVE = "dhcp-lan.v1"

///|
const MARKER = "dhcp-lan.v1.initialized"

///|
const MAGIC = b"OL-DHCP1"

///|
test "require the pinned state mount, including both read-only flags" {
  let info = "pos:\t0\nmnt_id:\t42\nino:\t2\n"
  let mount = "42 21 254:0 / /state rw,relatime - ext4 /dev/vda rw\n"
  assert_true(@linux.state_writable(info, mount))
  assert_false(
    @linux.state_writable(info, "42 21 254:0 / /state ro - ext4 /dev/vda rw\n"),
  )
  assert_false(
    @linux.state_writable(info, "42 21 254:0 / /state rw - ext4 /dev/vda ro\n"),
  )
  for
    bad in [
      "",
      mount + mount,
      "43 21 254:0 / /state rw - ext4 /dev/vda rw",
      "42 21 254:0 / / rw - ext4 /dev/vda rw",
      "42 21 254:0 /other /state rw - ext4 /dev/vda rw",
      "42 21 254:0 / /state rw - tmpfs tmpfs rw",
    ] {
    assert_true(
      (Some(@linux.state_writable(info, bad)) catch { _ => None }) is None,
    )
  }
  for
    bad in [
      "", "112233445566478899aabbccddeeff00", "11223344-5566-0788-99aa-bbccddeeff00",
    ] {
    assert_true((Some(boot_id(bad)) catch { _ => None }) is None)
  }
}

///|
async test "directory descriptor pins the original volume across a path replacement" {
  let root = @fs.tmpdir(prefix="pinned-volume")
  defer @fs.remove(root, recursive=true)
  @fs.mkdir(root + "/state")
  let directory = @fs.open(root + "/state", mode=ReadOnly)
  let fd = duplicate(directory.fd())
  directory.close()
  guard fd >= 0 else { fail("cannot pin folder") }
  defer ignore(@linux.close_fd(fd))
  assert_true(@fs.read_text("/proc/self/fdinfo/\{fd}").contains("mnt_id:"))
  let disk = test_volume("/proc/self/fd/\{fd}")
  @fs.rename(root + "/state", root + "/pinned")
  @fs.mkdir(root + "/state")
  let sample = archive_sample()
  restart(disk, sample.pool, 100UL).stop()
  disk.commit(sample, 100UL)
  assert_eq(@fs.readdir(root + "/state"), [])
  assert_true(@fs.exists(root + "/pinned/" + ARCHIVE))
  assert_eq(
    restart(disk, sample.pool, 101UL).snapshot().unwrap().leases,
    sample.leases,
  )
}

///|
async test "reboot preserves uncertain time once and worker restarts keep absolute deadlines" {
  let root = @fs.tmpdir(prefix="lease-boot")
  defer @fs.remove(root, recursive=true)
  let first = test_volume(root)
  let sample = archive_sample()
  let pool = sample.pool
  let path = root + "/" + ARCHIVE
  restart(first, pool, 100UL).stop()
  first.commit(sample, 100UL)
  assert_true(first.recover(pool, 99UL) is Invalid)
  assert_eq(
    restart(first, pool, 119UL).snapshot().unwrap().leases,
    sample.leases,
  )
  let second = {
    ..first,
    boot: boot_id("11223344-5566-4788-99aa-bbccddeeff01\n"),
  }
  let state = restart(second, pool, 5UL).snapshot().unwrap()
  assert_eq(state.leases[0].expires_at, 30UL)
  assert_eq(state.conflicts[0].expires_at, 50UL)
  assert_eq(state.holds[0].expires_at, 1200UL)
  let saved = @fs.read_binary(path)
  assert_true(saved[8:24].equal_to_bytes(second.boot))
  assert_eq(saved[24:32].to_owned(), b"\x00\x00\x00\x00\x00\x00\x00\x05")
  let same = restart(second, pool, 9UL).snapshot().unwrap()
  assert_true(second.checkpoint(root, state, same, 9UL))
  assert_true(@fs.read_binary(path) == saved)
  let third = {
    ..first,
    boot: boot_id("11223344-5566-4788-99aa-bbccddeeff02"),
  }
  let deadline = restart(third, pool, 25UL).snapshot().unwrap()
  assert_eq(deadline.leases[0].expires_at, 25UL)
  assert_eq(deadline.conflicts[0].expires_at, 45UL)
  assert_eq(deadline.holds[0].expires_at, 1195UL)
  let expired = restart(third, pool, 26UL).snapshot().unwrap()
  assert_eq(expired.leases, [])
  assert_eq(expired.conflicts, deadline.conflicts)
  assert_eq(expired.holds, deadline.holds)
  assert_eq(
    @fs.read_binary(path)[24:32].to_owned(),
    b"\x00\x00\x00\x00\x00\x00\x00\x1a",
  )
}

///|
async test "only a fresh disk or completed primary can begin allocation" {
  let root = @fs.tmpdir(prefix="lease-primary")
  defer @fs.remove(root, recursive=true)
  let disk = test_volume(root)
  let sample = archive_sample()
  let pool = sample.pool
  let path = root + "/" + ARCHIVE
  let marker = root + "/" + MARKER
  Recovery::Loading.publish(lan, root, 100UL)
  assert_eq(@fs.read_text(root + "/dhcp.storage"), "loading\n")
  assert_eq(@fs.read_text(root + "/leases"), "#invalid\n")
  @fs.write_text(root + "/settings", "current")
  @fs.write_text(root + "/settings.prev", "previous")
  @fs.write_text(path + ".tmp", "partial")
  assert_true(disk.recover(pool, 100UL) is Invalid)
  @fs.remove(path + ".tmp")
  // Interruption between the first empty archive and marker creation.
  let stage = root + "/.dhcp-lan.v1.init"
  @fs.write_text(stage, "partial archive")
  let empty = restart(disk, pool, 100UL).snapshot().unwrap()
  assert_false(@fs.exists(stage))
  @fs.remove(marker)
  @fs.write_text(stage, "partial marker")
  let fresh = disk.recover(pool, 100UL)
  assert_true(fresh is Ready(_))
  fresh.publish(lan, root, 100UL)
  assert_eq(@fs.read_text(root + "/dhcp.storage"), "ready\n")
  assert_eq(@fs.read_binary(marker), MAGIC)
  assert_false(@fs.exists(stage))
  assert_true(disk.checkpoint(root, empty, sample, 100UL))
  @fs.remove(marker)
  assert_true(disk.recover(pool, 100UL) is Invalid)
  @fs.write_binary(marker, MAGIC)
  @fs.rename(path, path + ".prev")
  let missing = disk.recover(pool, 101UL)
  assert_true(missing is Invalid)
  missing.publish(lan, root, 101UL)
  assert_eq(@fs.read_text(root + "/dhcp.storage"), "invalid\n")
  assert_eq(@fs.read_text(root + "/leases"), "#invalid\n")
  @fs.symlink(target=path + ".prev", path)
  assert_true(disk.recover(pool, 101UL) is Invalid)
  @fs.remove(path)
  @fs.write_text(path, "partial")
  assert_true(disk.recover(pool, 101UL) is Invalid)
  @fs.rename(path + ".prev", path)
  @fs.write_text(marker, "partial")
  assert_true(disk.recover(pool, 101UL) is Invalid)
  assert_eq(@fs.read_text(root + "/settings"), "current")
  assert_eq(@fs.read_text(root + "/settings.prev"), "previous")
}

///|
async test "a failed commit suppresses delivery and preserves all old commitments" {
  let root = @fs.tmpdir(prefix="lease-failure")
  defer @fs.remove(root, recursive=true)
  let disk = test_volume(root)
  let sample = archive_sample()
  restart(disk, sample.pool, 100UL).stop()
  disk.commit(sample, 100UL)
  let stage = root + "/" + ARCHIVE + ".tmp"
  @fs.mkdir(stage)
  @fs.write_text(stage + "/busy", "")
  assert_true(disk.checkpoint(root, sample, sample, 101UL))
  assert_false(disk.checkpoint(root, sample, { ..sample, holds: [], }, 101UL))
  assert_eq(@fs.read_text(root + "/dhcp.storage"), "failed\n")
  assert_eq(@fs.read_text(root + "/leases"), "#invalid\n")
  let restored = restart(disk, sample.pool, 102UL).snapshot().unwrap()
  assert_false(table_changed(sample, restored))
}

///|
async test "read-only media preserve conflict evidence without writing a marker or updating the archive" {
  let root = @fs.tmpdir(prefix="lease-read-only")
  defer @fs.remove(root, recursive=true)
  @fs.mkdir(root + "/state")
  let disk = test_volume(root + "/state")
  let read_only = { ..disk, writable: false, }
  let sample = archive_sample()
  let fresh = read_only.recover(sample.pool, 100UL)
  assert_true(fresh is ReadOnly(_))
  fresh.publish(lan, root, 100UL)
  assert_eq(@fs.read_text(root + "/leases"), "#pool 0 0 0 0 4 4\n")
  assert_eq(@fs.read_text(root + "/dhcp.storage"), "readonly\n")
  assert_eq(@fs.readdir(disk.root), [])
  restart(disk, sample.pool, 100UL).stop()
  disk.commit(sample, 100UL)
  let path = disk.root + "/" + ARCHIVE
  let before = @fs.read_binary(path)
  let loaded = read_only.recover(sample.pool, 120UL)
  guard loaded is ReadOnly(observer) else {
    fail("expected read-only observer")
  }
  loaded.publish(lan, root, 120UL)
  assert_true(
    @fs.read_text(root + "/leases").contains("#held 10.42.0.102 1300"),
  )
  @fs.write_text(root + "/leases.tmp", "untouched")
  assert_eq(observe_expiry(lan, observer, root, 120UL), Some(11000))
  assert_eq(observe_expiry(lan, observer, root, 130UL), Some(1000))
  assert_eq(@fs.read_text(root + "/leases.tmp"), "untouched")
  assert_eq(observe_expiry(lan, observer, root, 131UL), Some(20000))
  assert_true(@fs.read_text(root + "/leases").has_prefix("#pool 0 0 1 1 2 4\n"))
  assert_eq(observe_expiry(lan, observer, root, 1301UL), None)
  assert_eq(@fs.read_text(root + "/leases"), "#pool 0 0 0 0 4 4\n")
  assert_eq(@fs.read_text(root + "/dhcp.storage"), "readonly\n")
  observer.stop()
  // A new boot cannot write its identity back. Every worker must still
  // account for time elapsed since that boot when reading the old archive.
  let rebooted = {
    ..read_only,
    boot: boot_id("11223344-5566-4788-99aa-bbccddeeff01"),
  }
  for now in [30UL, 31UL] {
    guard rebooted.recover(sample.pool, now) is ReadOnly(worker) else {
      fail("read-only recovery allowed allocation or lost the archive")
    }
    defer worker.stop()
    let state = worker.snapshot().unwrap()
    if now == 30UL {
      assert_eq(state.leases, [{ ..sample.leases[0], expires_at: 30UL, }])
    } else {
      assert_true(state.leases.is_empty())
    }
    assert_eq(state.conflicts[0].expires_at, 50UL)
  }
  assert_true(@fs.read_binary(path) == before)
}

///|
async test "reservations affect only the current pool after restoring prior commitments" {
  let root = @fs.tmpdir(prefix="lease-reserved")
  defer @fs.remove(root, recursive=true)
  let disk = test_volume(root)
  let sample = archive_sample()
  let pool = sample.pool
  restart(disk, pool, 100UL).stop()
  disk.commit(sample, 100UL)
  let rows : Array[@dhcp.Reservation] = [
    { chaddr: b"\x02\x00\x00\x00\x00\x01", address: pool.last, },
    { chaddr: b"\x02\x00\x00\x00\x00\x02", address: pool.first, },
  ]
  let policy = disk.recover(pool, 101UL, reservations=rows)
  guard policy is Ready(engine) else { fail("expected reserved pool") }
  policy.publish(lan, root, 101UL)
  assert_true(@fs.read_text(root + "/leases").has_prefix("#pool 0 1 1 1 0 4\n"))
  assert_eq(engine.snapshot().unwrap().leases, sample.leases)
  engine.stop()
  let ordinary = restart(disk, pool, 102UL).snapshot().unwrap()
  assert_eq(ordinary.counts.available, 1)
  assert_eq(ordinary.conflicts, sample.conflicts)
  assert_eq(ordinary.holds, sample.holds)
}

///|
async test "an unavailable report after sync leaves the promise on disk" {
  let root = @fs.tmpdir(prefix="grant-report")
  defer @fs.remove(root, recursive=true)
  let disk = test_volume(root)
  let pool = test_pool()
  let engine = restart(disk, pool, 10UL)
  let empty = engine.snapshot().unwrap()
  ignore(engine.receive(10UL, discover()))
  let ack = engine.prepare(11UL, select(pool)).unwrap()
  let bound = engine.snapshot().unwrap()
  // No directory for either the report or the failure marker.
  let allowed = disk.checkpoint(root + "/absent", empty, bound, 11UL) catch {
    _ => false
  }
  assert_false(allowed)
  engine.stop()
  let replacement = restart(disk, pool, 12UL)
  defer replacement.stop()
  assert_true(ack.at(12UL) is None)
  assert_eq(replacement.snapshot().unwrap().leases, bound.leases)
}

///|
/// Reopen each file layout that a writer can leave at a commit boundary.
/// The rename case models a visible rename, without claiming power-loss
/// behavior for a directory that has not yet been synced.
async test "recovery reads only the visible primary across renewal checkpoints" {
  for cut in 0..<=3 {
    let root = @fs.tmpdir(prefix="renew-reopen")
    defer @fs.remove(root, recursive=true)
    let disk = test_volume(root)
    let pool = test_pool()
    let engine = restart(disk, pool, 10UL)
    ignore(engine.receive(10UL, discover()))
    let first = engine.prepare(10UL, select(pool)).unwrap()
    let bound = engine.snapshot().unwrap()
    disk.commit(bound, 10UL)
    assert_true(first.at(10UL) is Some(_))
    let req = { ..discover(), kind: Request, ciaddr: pool.first, xid: 99U, }
    let renewal = engine.prepare(14UL, req).unwrap()
    let bytes = lan.encode_archive(engine.snapshot().unwrap(), disk.boot, 14UL)
    let path = root + "/" + ARCHIVE
    let stage = path + ".tmp"
    if cut == 0 {
      @fs.write_binary(stage, bytes[:bytes.length() - 1].to_owned())
    } else {
      write_new(stage, bytes)
      if cut >= 2 {
        @fs.rename(stage, path)
      }
      if cut == 3 {
        disk.sync()
      }
    }
    engine.stop()
    let replacement = restart(disk, pool, 15UL)
    defer replacement.stop()
    assert_true(renewal.at(15UL) is None)
    let expected = if cut < 2 { 18UL } else { 22UL }
    let recovered = replacement.snapshot().unwrap()
    assert_eq(recovered.leases, [{ ..bound.leases[0], expires_at: expected, }])
    ignore(replacement.tick(expected))
    assert_eq(replacement.snapshot().unwrap().leases, recovered.leases)
    ignore(replacement.tick(expected + 1UL))
    assert_true(replacement.snapshot().unwrap().leases.is_empty())
  }
}
