///|
fn post(
  media : @rescue.Media,
  path : Bytes,
  platform~ : @rescue.Platform = Uefi,
  stage~ : @rescue.Stage = Idle,
  writable~ : Bool = true,
  query~ : Bytes = b"",
  headers_ok~ : Bool = true,
  size~ : Bytes? = Some(b"1792"),
) -> @rescue.Post {
  let observation : @rescue.Observation = { media, stage, }
  observation.post(
    platform,
    path[:],
    (path + query)[:],
    writable~,
    headers_ok~,
    size=size.map(v => v[:]),
  )
}

///|
test "block port and busy refusals precede scans and write checks" {
  for writable in [false, true] {
    for (path, english) in [(b"/check", false), (b"/en/check", true)] {
      assert_eq(
        post(
          Unverified,
          path,
          writable~,
          headers_ok=false,
          size=None,
          query=b"?probe=1",
        ),
        Check(english~),
      )
      assert_eq(post(Unverified, path, writable~, stage=Receiving), Unavailable)
      assert_eq(
        post(
          Unverified,
          path,
          writable~,
          stage=Receiving,
          platform=StandaloneUBoot,
        ),
        MethodNotAllowed,
      )
      assert_eq(post(Blank, path, writable~), MethodNotAllowed)
    }
  }
  assert_eq(
    post(Blank, b"/repair", stage=Receiving, headers_ok=false),
    Unavailable,
  )
}

///|
test "only the observed operation on a writable EFI image can request a reservation" {
  for media in @rescue.Media::all() {
    for action in [@rescue.Operation::Install, Repair] {
      let path = action.path()
      assert_eq(post(media, path, platform=StandaloneUBoot), MethodNotAllowed)
      assert_eq(post(media, path, writable=false), MethodNotAllowed)
      assert_eq(
        post(media, path, query=b"?probe=1", headers_ok=false),
        MethodNotAllowed,
      )
      if media.action() == Some(action) {
        assert_eq(post(media, path), Reserve(action, 1792))
        assert_eq(post(media, path, headers_ok=false, size=None), Forbidden)
      } else {
        assert_eq(post(media, path, headers_ok=false), MethodNotAllowed)
      }
    }
  }
}

///|
test "upload size retains its decimal width and both inclusive limits" {
  assert_eq(post(Blank, b"/install", size=None), TooLarge)
  for
    value in [
      b"", b"1791", b"50331649", b"99999999", b"000001792", b"179x", b"-1792",
    ] {
    assert_eq(post(Blank, b"/install", size=Some(value)), TooLarge)
  }
  assert_eq(
    post(Blank, b"/install", size=Some(b"00001792")),
    Reserve(Install, 1792),
  )
  assert_eq(
    post(Damaged, b"/repair", size=Some(b"50331648")),
    Reserve(Repair, 50331648),
  )
}
