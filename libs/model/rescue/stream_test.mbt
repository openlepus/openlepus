///|
fn stream_header() -> Bytes {
  // 128 KiB of kernel, one archive sector and the header itself.
  b"OLUP\x00\x00\x02\x00\x00\x02\x00\x00virt-a64OLIM" +
  Bytes::make(72, 0) +
  b"test-2" +
  Bytes::make(410, 0)
}

///|
test "OLUP preview derives exact dimensions without trusting the file size" {
  let header = stream_header()
  let length = 832 + 131072 + 1024
  guard @rescue.StreamPlan::parse(header, length) is Some(plan) else {
    fail("expected valid preview")
  }
  assert_eq(plan.payload, 132096)
  assert_eq(plan.prefix, 832)
  assert_eq(plan.blocks, 2)
  for n in [-1, 0, length - 1, length + 1, 2147483647] {
    assert_true(@rescue.StreamPlan::parse(header, n) is None)
  }
  for
    bad in [
      b"",
      header[:511].to_owned(),
      b"OLST" + header[4:].to_owned(),
      b"OLUP\xff\xff\xff\xff" + header[8:].to_owned(),
      header[:12].to_owned() + b"virt-x64" + header[20:].to_owned(),
      header[:20].to_owned() + b"OLI0" + header[24:].to_owned(),
      header[:96].to_owned() + b"/" + header[97:].to_owned(),
      header[:96].to_owned() + Bytes::make(416, 0),
      header[:103].to_owned() + b"x" + header[104:].to_owned(),
    ] {
    assert_true(@rescue.StreamPlan::parse(bad, length) is None)
  }
}

///|
test "only the next complete authenticated block advances the slot cursor" {
  let header = stream_header()
  let first = Bytes::make(32, 1)
  let last = Bytes::make(32, 2)
  let manifest = header + first + last
  let length = 832 + 132096
  let start = b"OLST" + header[4:].to_owned() + b"MZ"
  for bad in [b"", header, header + first, manifest + last] {
    assert_true(@rescue.StreamCursor::new(bad, length) is None)
  }
  guard @rescue.StreamCursor::new(manifest, length) is Some(cursor) else {
    fail("expected cursor")
  }
  for
    bad in [
      b"",
      start[:512].to_owned(),
      header + b"MZ",
      start[:512].to_owned() + b"XX",
    ] {
    assert_true(cursor.consume(131072, first, bad[:]) is None)
  }
  assert_true(cursor.consume(131072, last, start[:]) is None)
  assert_true(cursor.consume(131071, first, start[:]) is None)
  assert_eq(cursor.needed(), 131072)
  assert_eq(cursor.consume(131072, first, start[:]), Some(0))
  assert_eq(cursor.needed(), 1024)
  assert_true(cursor.consume(1024, first, b""[:]) is None)
  assert_true(cursor.consume(1023, last, b""[:]) is None)
  assert_eq(cursor.consume(1024, last, b""[:]), Some(131072))
  assert_eq(cursor.needed(), 0)
  assert_true(cursor.consume(0, last, b""[:]) is None)
  assert_true(cursor.consume(1024, last, b""[:]) is None)
}

///|
test "maximum kernel and archive yield a prefix under 13 KiB" {
  let header = b"OLUP\x00\x00\x00\x01\x00\x00\xf0\x01" +
    stream_header()[12:].to_owned()
  let length = 47 * 1048576 + 512 + 12832
  guard @rescue.StreamPlan::parse(header, length) is Some(plan) else {
    fail("maximum package")
  }
  assert_eq(plan.blocks, 377)
  assert_eq(plan.prefix, 12832)
}

///|
test "readback checks both signed components at padded slot-relative offsets" {
  let kernel = Bytes::make(32, 1)
  let archive = Bytes::make(32, 2)
  let digest = Bytes::make(32, 3)
  // A 513-byte kernel occupies two sectors. Neither the signature nor the
  // digest table belongs on disk.
  let header = b"OLUP\x01\x02\x00\x00\x00\x02\x00\x00virt-a64OLIM" +
    Bytes::make(8, 0) +
    kernel +
    archive +
    stream_header()[96:].to_owned()
  guard @rescue.StreamCursor::new(header + digest, 800 + 2048) is Some(cursor) else {
    fail("expected a single-block slot")
  }
  let checks = []
  fn check(offset : Int32, size : Int32, expected : BytesView) -> Bool {
    checks.push((offset, size, expected.to_owned()))
    true
  }
  assert_true(cursor.readback() is None)
  assert_false(cursor.verify_components(check))
  assert_true(checks.is_empty())
  let start = b"OLST" + header[4:].to_owned() + b"MZ"
  assert_eq(cursor.consume(2048, digest, start[:]), Some(0))
  guard cursor.readback() is Some([image, archive_check]) else {
    fail("expected two component digests")
  }
  assert_eq(
    (image.offset, image.length, image.digest.to_owned()),
    (512, 513, kernel),
  )
  assert_eq(
    (
      archive_check.offset,
      archive_check.length,
      archive_check.digest.to_owned(),
    ),
    (1536, 512, archive),
  )
  assert_true(cursor.verify_components(check))
  assert_eq(checks, [(512, 513, kernel), (1536, 512, archive)])
  let mut calls = 0
  assert_false(
    cursor.verify_components((_, _, _) => {
      calls += 1
      false
    }),
  )
  assert_eq(calls, 1)
  assert_false(cursor.verify_components((_, _, hash) => hash == kernel[:]))
}

///|
test "Compact streams require a board-specific verifier and FIT magic" {
  let original = stream_header()
  let header = original[:12].to_owned() + b"bpi-r3sd" + original[20:].to_owned()
  let length = 832 + 132096
  let digest = Bytes::make(32, 1)
  assert_true(@rescue.StreamPlan::parse(original, length, compact=true) is None)
  assert_true(@rescue.StreamPlan::parse(header, length) is None)
  let manifest = header + digest + digest
  assert_true(@rescue.StreamCursor::new(manifest, length) is None)
  let c = @rescue.StreamCursor::new(manifest, length, compact=true).unwrap()
  let slot = b"OLST" + header[4:].to_owned()
  assert_eq(c.consume(131072, digest, (slot + b"MZ00")[:]), None)
  assert_eq(c.consume(131072, digest, (slot + b"\xd0\x0d\xfe\xed")[:]), Some(0))
}
