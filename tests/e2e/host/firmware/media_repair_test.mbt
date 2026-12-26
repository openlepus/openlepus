///|
async fn repair_media(active : String) -> Unit {
  with_media(m => {
    let path = m.dir + "/repair"
    let factory = media_file("factory.img")
    ignore(run("cp", ["--sparse=always", factory, path]))
    let (next, start, part) = if active == "A" {
      ("B", slot_b, 8)
    } else {
      ("A", slot_a, 7)
    }
    patch(path, 4096, @utf8.encode(active + "OK!"))
    if active == "B" {
      patch(path, slot_b, m.factory[256:])
    }
    patch(path, 48 * mib, b"retained")
    async fn protected_data() -> Array[Bytes] {
      [
        digest(path, end=4608),
        digest(path, start=5120, end=start),
        digest(path, start=start + m.trial.length() - 256),
      ]
    }
    let before = protected_data()
    for stop in [40, part, 0] {
      m.apply([path], m.trial, 2, if stop == 0 { 0 } else { 5 }, interrupt=stop)
      assert_eq(protected_data(), before)
      if stop != 40 {
        assert_true(
          region(path, start, m.trial.length() - 256)[:] == m.trial[256:],
        )
      }
      let expected = if stop == 0 {
        @lab.join_bytes([@utf8.encode(next + "OK!"), Bytes::make(508, 0)])
      } else {
        region(factory, 4608, 512)
      }
      assert_eq(region(path, 4608, 512), expected)
    }
    let pending = digest(path)
    m.apply([path], m.factory, 2, 4)
    assert_eq(digest(path), pending)
  })
}

///|
async test "repair protects identity, settings and confirmed A" {
  repair_media("A")
}

///|
async test "repair protects identity, settings and confirmed B" {
  repair_media("B")
}
