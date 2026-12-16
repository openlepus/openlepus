///|
async test "a single pool snapshot supplies counts and lease evidence without private data" {
  let root = @fs.tmpdir(prefix="lan-pool")
  defer @fs.remove(root, recursive=true)
  let reader = State(root)
  let path = reader.path(Leases)
  let storage = reader.path(LeaseStorage)
  let summary = "#pool 1 1 1 0 0 4\n"
  @fs.write_text(
    path,
    summary +
    "420 02:00:00:00:00:01 10.42.0.102 peer * * 42\n#declined 10.42.0.103 600\n",
  )
  let (leases, epoch, pool) = reader.lease_table()
  assert_true(epoch is Some(_))
  assert_true(leases is [{ name: "peer", .. }])
  assert_eq(
    pool,
    Some({ offered: 1, bound: 1, declined: 1, held: 0, available: 0, total: 4, }),
  )
  assert_eq(dhcp_status(reader.lease_storage(), pool), {
    storage: Invalid,
    pool: None,
  })
  for
    (text, expected) in [
      ("loading", @model.LeaseStorage::Loading),
      ("ready", Ready),
      ("invalid", Invalid),
      ("failed", Failed),
      ("readonly", ReadOnly),
      ("unknown", Invalid),
    ] {
    @fs.write_text(storage, text + "\n")
    let status = dhcp_status(reader.lease_storage(), pool)
    assert_eq(status.storage, expected)
    assert_eq(
      status.pool,
      if expected is (Ready | ReadOnly) {
        pool
      } else {
        None
      },
    )
  }
  @fs.write_text(storage, "ready\n")
  assert_eq(dhcp_status(reader.lease_storage(), None), {
    storage: Invalid,
    pool: None,
  })
  for
    malformed in [
      "#invalid",
      "#pool 0 0 0 0 0 0",
      "#pool 1 0 0 0 3 3",
      "#pool 0 0 0 0 4",
      "#pool -1 0 0 0 4 4",
      "#pool 1 0 0 0 0 2147483648",
      summary + summary,
    ] {
    @fs.write_text(path, malformed)
    assert_eq(reader.lease_table(), ([], None, None))
  }
}

///|
test "admission protects a reservation against competing grants and quarantines" {
  let base = @model.Settings::initial()
  let owner = "02:00:00:00:00:ab"
  let settings = {
    ..base,
    reservations: [{ mac: owner, address: base.first, }],
  }
  let summary = "#pool 0 1 0 0 49 51"
  let lease = "100 02:00:00:00:00:AB \{base.first} peer * * 900"
  assert_false(conflicts(settings, [summary, lease], 5UL, 101UL))
  let rival = "100 02:00:00:00:00:CD \{base.first} peer * * 900"
  for line in [rival, "#held \{base.first} 900", "#declined \{base.first} 900"] {
    assert_true(conflicts(settings, [summary, line], 900UL, 101UL))
    assert_false(
      conflicts(
        settings,
        [summary, line],
        900UL,
        101UL,
        existing=settings.reservations,
      ),
    )
    assert_false(conflicts(settings, [summary, line], 901UL, 1UL))
    assert_false(conflicts(base, [summary, line], 900UL, 1UL))
  }
  for line in ["#invalid", "#pool 0 0 1 1 1 1", "#held \{base.first} ?"] {
    try conflicts(settings, [line], 10UL, 1UL) catch {
      _ => ()
    } noraise {
      _ => fail("unverified state allowed a reservation")
    }
  }
}
