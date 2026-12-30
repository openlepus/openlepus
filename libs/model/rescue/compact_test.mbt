///|
test "Compact region boundaries exclude recovery, state and adjacent records" {
  for
    (region, start, length) in [
      (@rescue.CompactRegion::Receipt, 90112, 1),
      (Selection, 90113, 1),
      (Fit, 131072, 32768),
      (Root, 229376, 32768),
    ] {
    assert_true(region.contains(start, length))
    assert_true(region.contains(start + length - 1, 1))
    assert_false(region.contains(start - 1, 2))
    assert_false(region.contains(start + length, 1))
    assert_false(region.contains(start + length - 1, 2))
    assert_false(region.contains(start, 0))
    assert_false(region.contains(start, -1))
    assert_false(region.contains(start, 2147483647))
    assert_false(region.contains(2147483647, 1))
    assert_false(region.contains(-2147483648, 1))
  }
}

///|
test "Compact never retries an unconfirmed boot or bypasses explicit Rescue" {
  for
    (selection, expected) in [
      (@rescue.CompactSelection::Unavailable, @rescue.CompactBoot::Rescue),
      (Pending, ConsumeTrial),
      (Attempted, Rescue),
      (Confirmed, BootConfirmed),
    ] {
    assert_eq(selection.boot(false, true), expected)
    assert_eq(selection.boot(true, true), Rescue)
    assert_eq(selection.boot(false, false), Rescue)
    assert_eq(selection.boot(true, false), Rescue)
  }
}

///|
test "Compact updates write only the inactive system and cannot repeat a trial" {
  let fresh : @rescue.CompactBaseline = Fresh
  let invalid : @rescue.CompactBaseline = Invalid
  assert_eq(fresh.target(Install, true), Some(A))
  assert_eq(fresh.target(Repair, true), None)
  assert_eq(fresh.handoff(false, Pending, true), Consume(A))
  assert_eq(fresh.handoff(false, Attempted, true), Rescue)
  assert_eq(invalid.handoff(false, Pending, true), Rescue)
  for action in [@rescue.Operation::Install, Repair] {
    assert_eq(invalid.target(action, true), None)
  }
  for
    (active, other) in [
      (@rescue.CompactSlot::A, @rescue.CompactSlot::B),
      (B, A),
    ] {
    let current : @rescue.CompactBaseline = Active(active)
    assert_eq(current.target(Install, true), None)
    assert_eq(current.target(Repair, false), None)
    assert_eq(current.target(Repair, true), Some(other))
    assert_eq(current.handoff(true, Pending, true), Rescue)
    assert_eq(current.handoff(false, Pending, false), Boot(active))
    assert_eq(current.handoff(false, Pending, true), Consume(other))
    for state in [@rescue.CompactSelection::Unavailable, Attempted, Confirmed] {
      assert_eq(current.handoff(false, state, true), Boot(active))
    }
    for
      (region, a, b, size) in [
        (@rescue.CompactRegion::Receipt, 90112, 90114, 1),
        (Selection, 90113, 90115, 1),
        (Fit, 131072, 262144, 32768),
        (Root, 229376, 294912, 32768),
      ] {
      let start = if other == A { a } else { b }
      assert_true(other.contains(region, start, size))
      assert_false(active.contains(region, start, 1))
      assert_false(other.contains(region, start - 1, 1))
      assert_false(other.contains(region, start + size - 1, 2))
      assert_false(other.contains(region, 163840, 1))
      assert_false(other.contains(region, -2147483648, 1))
      assert_false(other.contains(region, start, 2147483647))
    }
  }
}

///|
test "Factory records retain the newest confirmation across interrupted writes and failed trials" {
  let header = b"OLUP\x01\x00\x00\x00\x00\x02\x00\x00" + Bytes::make(500, 1)
  let digest = Bytes::make(32, 2)
  let tail = digest + Bytes::make(472, 0)
  let blank = Bytes::make(512, 0)
  let a = @rescue.CompactSlot::A
  let b = @rescue.CompactSlot::B
  let good = b"OLR3GOOD" + tail
  let first = a.receipt(1, header, digest)
  let second = b.receipt(2, header, digest)
  let empty = b.decode(blank, blank, digest).unwrap()
  let one = a.decode(first, good, digest).unwrap()
  let two = b.decode(second, good, digest).unwrap()
  assert_eq(@rescue.compact_baseline(empty, empty), (Fresh, 0))
  assert_eq(@rescue.compact_baseline(one, empty), (Active(A), 1))
  for record in [blank, b"OLR3PEND" + tail, b"OLR3TRIE" + tail] {
    let staging = b.decode(second, record, digest).unwrap()
    assert_eq(@rescue.compact_baseline(one, staging), (Active(A), 1))
  }
  assert_eq(@rescue.compact_baseline(one, two), (Active(B), 2))
  let three = a.decode(a.receipt(3, header, digest), good, digest).unwrap()
  assert_eq(@rescue.compact_baseline(three, two), (Active(A), 3))
  assert_eq(@rescue.compact_baseline(three, empty), (Invalid, 0))
  assert_true(a.decode(first, good, Bytes::make(32, 3)) is None)
  assert_true(a.decode(first, b"OLR3GOIE" + tail, digest) is None)
  assert_true(b.decode(first, good, digest) is None)
  assert_true(b.decode(b.receipt(3, header, digest), good, digest) is None)
}
