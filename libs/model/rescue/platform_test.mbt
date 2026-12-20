///|
test "the standalone ABI cannot claim a disk observation or a write action" {
  let platform = @rescue.Platform::StandaloneUBoot
  assert_eq(platform.network(), RawEthernet)
  assert_false(platform.block_io())
  for result in [-1, 0, 1, 2, 3] {
    assert_eq(platform.media(result), Some(Unavailable))
  }
  assert_eq(@rescue.Media::Unavailable.action(), None)
  assert_eq(
    @rescue.Observation::parse("unavailable idle"),
    Some({ media: Unavailable, stage: Idle, }),
  )
}

///|
test "UEFI requires an open disk before requesting sector reads" {
  let platform = @rescue.Platform::Uefi
  assert_eq(platform.network(), SimpleNetworkProtocol)
  assert_true(platform.block_io())
  assert_eq(platform.media(1), None)
  for
    (result, expected) in [
      (-1, @rescue.Media::Unreadable),
      (0, Missing),
      (2, Multiple),
      (3, Unsupported),
      (4, Unreadable),
    ] {
    assert_eq(platform.media(result), Some(expected))
    assert_eq(expected.action(), None)
  }
}
