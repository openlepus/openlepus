///|
async test "interrupted install retries only identical media and activates last" {
  with_media(m => {
    let path = m.blank("install")
    let factory = media_file("factory.img")
    m.apply([path], m.factory, 1, 5, interrupt=40)
    assert_true(region(path, 4096, 1024) == Bytes::make(1024, 0))
    let partial = digest(path)
    m.apply([path], m.trial, 1, 4)
    assert_eq(digest(path), partial)
    // A valid receipt cannot authorize a trial, an extra sector after the
    // authenticated image or unrelated data at the far end of the disk.
    for offset in [4608, slot_a + m.factory.length() - 256, 144 * mib] {
      patch(path, offset, b"*")
      let changed = digest(path)
      m.apply([path], m.factory, 1, 4)
      assert_eq(digest(path), changed)
      patch(path, offset, b"\x00")
    }
    for part in [5, 6, 7] {
      m.apply([path], m.factory, 1, 5, interrupt=part)
      assert_true(
        region(path, slot_a, m.factory.length() - 256)[:] == m.factory[256:],
      )
      for (offset, stage) in [(5120, 5), (0, 6)] {
        assert_eq(
          region(path, offset, 512),
          if part > stage {
            region(factory, offset, 512)
          } else {
            Bytes::make(512, 0)
          },
        )
      }
      assert_true(region(path, 4096, 1024) == Bytes::make(1024, 0))
    }
    m.apply([path], m.factory, 1, 0)
    for (a, b) in [(0, 5632), (6144, 145 * mib)] {
      assert_eq(digest(path, start=a, end=b), digest(factory, start=a, end=b))
    }
    let installed = digest(path)
    m.apply([path], m.factory, 1, 4)
    assert_eq(digest(path), installed)
  })
}
