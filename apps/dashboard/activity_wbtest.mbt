///|
test "device actions keep writer order and local receipts never borrow success" {
  let receipt = "12345678-1234-5678-abcd-000000000001"
  let other = "12345678-1234-5678-abcd-000000000002"
  let start : @model.JournalEntry = {
    seq: 1,
    first: 4UL,
    last: 4UL,
    count: 1,
    subject: Wired,
    kind: Checking,
    operation: Some(receipt),
  }
  let manager : @model.JournalWindow = {
    writer: Manager,
    boot: receipt,
    generation: other,
    entries: [start, { ..start, seq: 2, kind: Accepted, }],
    evicted: 0,
    dropped: 0,
    failures: 0,
    stale: false,
  }
  let network : @model.JournalWindow = {
    ..manager,
    writer: Network,
    entries: [
      { ..start, kind: Applying, },
      { ..start, seq: 2, kind: TrialActive, },
      {
        ..start,
        seq: 3,
        first: 5UL,
        last: 5UL,
        kind: Confirmed,
        operation: Some(other),
      },
    ],
  }
  let rows = timeline(Some({ manager: Some(manager), network: Some(network), }))
  let tracked : Follow = { ticket: 1, awaiting: false, id: Some(receipt), }
  let own = related_steps(rows, Wired, Some(tracked))
  assert_eq(own.map(r => r.kind), [Checking, Accepted, Applying, TrialActive])
  assert_eq(subsequent_step(Some(network), own[3]), Some(network.entries[2]))
  assert_eq(subsequent_step(None, own[3]), None)
  assert_eq(related_steps(rows, Wired, None).map(r => r.kind), [Confirmed])
  assert_eq(related_steps(rows, Wireless, Some(tracked)), [])
  assert_eq(
    related_steps(network.entries[2:].to_owned(), Wired, Some(tracked)),
    [],
  )
  tracked.id = None
  assert_eq(related_steps(rows, Wired, Some(tracked)), [])
  assert_eq(keep_last(None, Some(manager)), Some({ ..manager, stale: true, }))
  assert_eq(keep_last(Some(manager), None), Some(manager))
}

///|
test "a failed confirmation can be followed by the activation's rollback" {
  let activation = "12345678-1234-5678-abcd-000000000001"
  let confirmation = "12345678-1234-5678-abcd-000000000002"
  let failed : @model.JournalEntry = {
    seq: 1,
    first: 8UL,
    last: 8UL,
    count: 1,
    subject: Wired,
    kind: SaveFailed,
    operation: Some(confirmation),
  }
  let rollback = {
    ..failed,
    seq: 2,
    kind: RolledBack,
    operation: Some(activation),
  }
  let network : @model.JournalWindow = {
    writer: Network,
    boot: activation,
    generation: confirmation,
    entries: [
      failed,
      rollback,
      { ..rollback, seq: 3, subject: Wireless, },
      { ..rollback, seq: 4, kind: Applying, },
      { ..rollback, seq: 5, kind: Confirmed, },
    ],
    evicted: 0,
    dropped: 0,
    failures: 0,
    stale: false,
  }
  assert_eq(subsequent_step(Some(network), failed), Some(rollback))
  assert_eq(subsequent_step(Some(network), rollback), None)
}
