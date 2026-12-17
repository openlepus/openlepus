///|
const ID = "02345678-1234-4567-89ab-123456789abc"

///|
test "only consecutive retries coalesce and sealed uptime never drifts" {
  let log = Writer(Network)
  log.append(Wired, Failed, None, 100UL)
  log.append(Wired, Failed, None, 102UL)
  let first = log.snapshot(ID, ID, 12UL, 103UL)
  assert_true(
    first.entries is [{ seq: 1, first: 9UL, last: 11UL, count: 2, .. }],
  )
  log.append(Wired, Failed, None, 104UL)
  log.append(Wired, Failed, Some(ID), 105UL)
  log.append(Wireless, Failed, Some(ID), 105UL)
  log.append(Wired, Failed, Some(ID), 105UL)
  log.append(Wired, Confirmed, Some(ID), 105UL)
  log.append(Wired, Confirmed, Some(ID), 105UL)
  let latest = log.snapshot(ID, ID, 14UL, 105UL)
  assert_eq(latest.entries.length(), 6)
  assert_true(
    latest.entries[0] is { seq: 1, first: 9UL, last: 13UL, count: 3, .. },
  )
  assert_eq(first.entries[0].count, 2)
  assert_eq(log.snapshot(ID, ID, 50UL, 300UL), latest)
  assert_true(latest.valid(Network))
}

///|
test "overflow, rejected inputs, pending work and encoded bytes are bounded independently" {
  let log = Writer(Network)
  for i in 0..<1000 {
    log.append(
      Service(WirelessDhcpDns),
      if i % 2 == 0 {
        Missing
      } else {
        DurabilityUnknown
      },
      Some(ID),
      200UL,
    )
  }
  log.record(Wireless, Applying, operation=Some("private-wireless-password"))
  let window = log.snapshot(ID, ID, 220UL, 201UL)
  assert_eq(window.evicted, 1000 - @model.JOURNAL_CAPACITY)
  assert_eq(window.dropped, 1)
  assert_eq(window.failures, 0)
  assert_eq(window.entries.length(), @model.JOURNAL_CAPACITY)
  assert_eq(window.entries[0].seq, window.evicted + 1)
  assert_eq(window.entries.last().unwrap().seq, 1000)
  assert_true(window.valid(Network))
  assert_false(
    @utf8.decode(encode(window)).contains("private-wireless-password"),
  )
  assert_eq(log.pending.try_get(), Some(()))
  assert_eq(log.pending.try_get(), None)
  let full = {
    ..window,
    failures: 2147483647,
    dropped: 2147483647,
    evicted: 2147483647 - @model.JOURNAL_CAPACITY,
    entries: window.entries.map(row => {
      ..row,
      seq: 2147483647 - 1000 + row.seq,
      kind: DurabilityUnknown,
      count: 2147483647,
      first: 18446744073709551615UL,
      last: 18446744073709551615UL,
    }),
  }
  assert_true(full.valid(Network))
  assert_true(encode(full).length() <= MAX_BYTES)
}
