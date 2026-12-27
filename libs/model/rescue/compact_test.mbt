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
