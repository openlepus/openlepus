///|
test "only single admits a real provider and only Direct admits fixture intent" {
  for layout in [b"separate", b"family", b"single"] {
    assert_true(profile(layout, None) is Some(Fixtures))
    assert_true(profile(layout + b"-init", Some("combined")) is Some(Direct))
    assert_true(profile(layout + b"-init", Some("native")) is None)
  }
  assert_true(profile(b"family", Some("dns")) is None)
  assert_true(profile(b"single\x00", None) is None)
  assert_true(profile(b"single", Some("split")) is None)
  for line in [b"disable-dhcp", b"enable-dhcp", b"stale-dhcp", b"change-dhcp"] {
    assert_true(Direct.command(line) is Some(Intent))
    assert_true(Fixtures.command(line) is None)
  }
  assert_true(Direct.command(b"snapshot-disabled") is Some(Snapshot(true)))
  assert_true(Fixtures.command(b"snapshot-disabled") is None)
  assert_true(Direct.command(b"kill-manager") is None)
  assert_true(Fixtures.command(b"restart") is Some(Interrupt(MANAGER)))
}

///|
test "real profiles can only observe and interrupt their own workers" {
  for name in ["native", "dhcp", "dns"] {
    let plan = profile(b"single", Some(name)).unwrap()
    assert_true(plan.command(b"snapshot") is Some(Snapshot(false)))
    assert_eq(
      plan.command(b"kill-dhcp") is Some(Interrupt(DHCP)),
      name != "dns",
    )
    assert_eq(plan.command(b"kill-dns") is Some(Interrupt(DNS)), name != "dhcp")
    for
      line in [
        b"restart", b"kill-owner", b"reboot", b"disable-dhcp", b"duplicate-owner",
        b"snapshot-disabled", b"kill-dns\x00", b"wan-status",
      ] {
      assert_true(plan.command(line) is None)
    }
  }
}

///|
#borrow(path)
extern "C" fn pidfile(path : Bytes) -> Int32 = "pidfile"

///|
async test "a missing PID is distinct from an invalid or truncated sample" {
  let dir = @fs.tmpdir(prefix="lepus-census")
  defer @fs.remove(dir, recursive=true)
  let file = dir + "/pid"
  let path = @utf8.encode(file + "\u0000")
  assert_eq(pidfile(path), 0)
  for
    data in [
      "", "1", "02", "2x", "23\n\n", "23\u0000", "2147483648", "1234567890\n2",
    ] {
    @fs.write_text(file, data)
    assert_eq(pidfile(path), -1)
  }
  for data in ["123", "123\n"] {
    @fs.write_text(file, data)
    assert_eq(pidfile(path), 123)
  }
}

///|
#borrow(data, key)
extern "C" fn field(data : Bytes, key : Bytes) -> Int64 = "field"

///|
test "proc fields preserve zero, missing metrics and KiB" {
  let key = b"\nPss:\x00"
  assert_eq(field(b"\nPss:\t0 kB\n\x00", key), 0L)
  assert_eq(field(b"\nPss:\t91 kB\n\x00", key), 91L)
  for
    bad in [
      b"\nSwapPss: 1 kB\n\x00", b"\nPss: 1a\n\x00", b"\nPss: 9223372036854775809\n\x00",
    ] {
    assert_eq(field(bad, key), -1L)
  }
}
