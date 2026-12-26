///|
test "recognize only the four exact little-endian partition extents" {
  let entry = b"\x00\x00\x00\x00\x83\x00\x00\x00"
  let mbr = Bytes::make(446, 0) +
    entry +
    b"\x00\x08\x00\x00\x00\x80\x00\x00" +
    entry +
    b"\x00\x88\x00\x00\x00\x00\x01\x00" +
    entry +
    b"\x00\x88\x01\x00\x00\x00\x03\x00" +
    entry +
    b"\x80\x00\x00\x00\x80\x00\x00\x00" +
    b"\x55\xaa"
  let marker = b"OLRCvirt-a64" + Bytes::make(500, 0)
  assert_true(@rescue.supported(mbr, marker))
  for i in [450, 454, 458, 466, 470, 474, 482, 486, 490, 498, 502, 506, 510] {
    let changed = mbr.to_fixedarray()
    changed[i] = 0xff
    assert_false(@rescue.supported(Bytes::from_array(changed[:]), marker))
  }
}

///|
test "recognition is conservative and independent of presentation" {
  let states : Array[@rescue.Media] = [
    Missing,
    Unverified,
    Blank,
    Incomplete,
    Unsupported,
    Damaged,
    Recognized,
    Unreadable,
    Multiple,
  ]
  let keys = Map([])
  for state in states {
    assert_false(keys.contains(state.code()))
    keys[state.code()] = true
  }
  assert_false(@rescue.supported(b"", b""))
  assert_false(@rescue.supported(Bytes::make(512, 0), b"OLRCvirt-a64"))
  assert_false(@rescue.has_header(b"OLST"))
  assert_false(@rescue.has_header(Bytes::make(512, 0)))
}

///|
test "slot header must match model and bounded payload lengths" {
  let bytes = FixedArray::make(512, b'\x00')
  for i, b in b"OLST\x00\x02\x00\x00\x00\x02\x00\x00virt-a64" {
    bytes[i] = b
  }
  assert_true(@rescue.has_header(Bytes::from_array(bytes[:])))
  bytes[8] = 1
  assert_false(@rescue.has_header(Bytes::from_array(bytes[:])))
  bytes[8] = 0
  bytes[7] = 2
  assert_false(@rescue.has_header(Bytes::from_array(bytes[:])))
  bytes[7] = 0
  bytes[12] = 0
  assert_false(@rescue.has_header(Bytes::from_array(bytes[:])))
}

///|
test "only known media can offer a write operation and unknown progress fails closed" {
  for
    state in [
      @rescue.Media::Missing,
      Unverified,
      Unsupported,
      Multiple,
      Unreadable,
    ] {
    assert_eq(state.action(), None)
  }
  for state in [@rescue.Media::Blank, Incomplete] {
    assert_eq(state.action(), Some(Install))
  }
  for state in [@rescue.Media::Recognized, Damaged] {
    assert_eq(state.action(), Some(Repair))
  }
  assert_eq(@rescue.Operation::Install.path(), b"/install")
  assert_eq(@rescue.Operation::Repair.path(), b"/repair")
  for
    code in [
      "received", "verified", "installed", "repaired", "denied", "update_invalid",
      "wrong_disk", "update_failed",
    ] {
    let stage = @rescue.Transfer::parse(code)
    assert_true(stage != Interrupted)
  }
  assert_eq(@rescue.Transfer::parse(""), Interrupted)
}

///|
test "reject a retired slot even when all lengths and the board match" {
  let header = b"MNT5\x00\x02\x00\x00\x00\x02\x00\x00virt-a64" +
    Bytes::make(492, b'\x00')
  assert_false(@rescue.has_header(header))
  assert_true(@rescue.has_header(b"OLST" + header[4:].to_owned()))
}
