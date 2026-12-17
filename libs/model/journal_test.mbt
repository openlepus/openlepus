///|
test "journal metadata, order and operation IDs are scoped to the writer" {
  let id = "02345678-1234-4567-89ab-123456789abc"
  let row : @model.JournalEntry = {
    seq: 1,
    first: 4UL,
    last: 8UL,
    count: 2,
    subject: Service(LanDhcpDns),
    kind: Missing,
    operation: Some(id),
  }
  let window : @model.JournalWindow = {
    writer: Network,
    boot: id,
    generation: id,
    entries: [row],
    evicted: 0,
    dropped: 0,
    failures: 0,
    stale: false,
  }
  assert_true(window.valid(Network))
  assert_false(window.valid(Manager))
  assert_eq(row.kind.severity(), Warning)
  assert_eq(@model.EventKind::Confirmed.severity(), Info)
  assert_eq(@model.EventKind::SaveFailed.severity(), Error)
  for
    bad in [
      { ..window, boot: "private", },
      { ..window, generation: "023456781234-4567-89ab-123456789abc-", },
      { ..window, dropped: -1, },
      { ..window, failures: -1, },
      { ..window, evicted: 2147483647, },
      { ..window, entries: [row, row], },
      { ..window, entries: [{ ..row, first: 9UL, }], },
      { ..window, entries: [{ ..row, count: 0, }], },
      { ..window, entries: [{ ..row, operation: Some("private-setting"), }], },
      { ..window, entries: [row, { ..row, seq: 2, }], },
      {
        ..window,
        entries: Array::makei(@model.JOURNAL_CAPACITY + 1, i => {
          ..row,
          seq: i + 1,
          first: 8UL,
        }),
      },
    ] {
    assert_false(bad.valid(Network))
  }
}
