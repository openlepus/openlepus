///|
fn media_mbr() -> Bytes {
  let entry = b"\x00\x00\x00\x00\x83\x00\x00\x00"
  Bytes::make(446, 0) +
  entry +
  b"\x00\x08\x00\x00\x00\x80\x00\x00" +
  entry +
  b"\x00\x88\x00\x00\x00\x00\x01\x00" +
  entry +
  b"\x00\x88\x01\x00\x00\x00\x03\x00" +
  entry +
  b"\x80\x00\x00\x00\x80\x00\x00\x00" +
  b"\x55\xaa"
}

///|
fn media_header() -> Bytes {
  b"OLST\x00\x02\x00\x00\x00\x02\x00\x00virt-a64" + Bytes::make(492, 0)
}

///|
fn drive_media(
  sectors : Map[Int32, Bytes],
  interactive~ : Bool = false,
  full~ : Bool = false,
  blank~ : Bool? = None,
) -> (@rescue.Media, Array[Int32], Bool) raise {
  let probe = @rescue.MediaProbe::new(interactive~, full~)
  let reads = []
  let mut scanned = false
  for _ in 0..<16 {
    match probe.action() {
      ReadSector(lba) => {
        reads.push(lba)
        probe.sector(lba, sectors.get(lba))
      }
      ScanBlank => {
        scanned = true
        probe.blank(blank)
      }
      Done(result) => return (result, reads, scanned)
    }
  }
  fail("media probe did not terminate")
}

///|
test "sampled zero sectors never establish a blank disk" {
  let zero = Bytes::make(@rescue.SECTOR_BYTES, 0)
  let samples : Array[Int32] = [
    0,
    1,
    @rescue.LAYOUT_SECTOR,
    @rescue.SLOT_A_SECTOR,
    @rescue.SLOT_B_SECTOR,
    @rescue.DIRECT_SECTORS - 1,
  ]
  let disk : Map[Int32, Bytes] = Map([])
  for lba in samples {
    disk[lba] = zero
  }
  assert_eq(drive_media(disk), (Unverified, samples, false))
  assert_eq(
    drive_media(disk, full=true, blank=Some(true)),
    (Blank, samples, true),
  )
  assert_eq(
    drive_media(disk, full=true, blank=Some(false)),
    (Unsupported, samples, true),
  )
  assert_eq(drive_media(disk, full=true), (Unreadable, samples, true))
  disk[@rescue.SLOT_A_SECTOR] = b"x" + Bytes::make(511, 0)
  let (result, reads, scanned) = drive_media(disk, full=true, blank=Some(true))
  assert_eq(result, Unsupported)
  assert_false(scanned)
  assert_eq(reads, [0, 1, @rescue.LAYOUT_SECTOR, @rescue.SLOT_A_SECTOR])
}

///|
test "known layout checks slots in order and distinguishes damage" {
  let zero = Bytes::make(@rescue.SECTOR_BYTES, 0)
  let disk : Map[Int32, Bytes] = Map([])
  disk[0] = media_mbr()
  disk[@rescue.LAYOUT_SECTOR] = b"OLRCvirt-a64" + Bytes::make(500, 0)
  disk[@rescue.SLOT_A_SECTOR] = media_header()
  disk[@rescue.SLOT_B_SECTOR] = zero
  let (first, first_reads, _) = drive_media(disk)
  assert_eq(first, Recognized)
  assert_eq(first_reads, [0, @rescue.LAYOUT_SECTOR, @rescue.SLOT_A_SECTOR])
  disk[@rescue.SLOT_A_SECTOR] = zero
  disk[@rescue.SLOT_B_SECTOR] = media_header()
  assert_eq(drive_media(disk).0, Recognized)
  disk[@rescue.SLOT_B_SECTOR] = zero
  assert_eq(drive_media(disk).0, Damaged)
  disk[@rescue.LAYOUT_SECTOR] = zero
  assert_eq(drive_media(disk).0, Unsupported)
}

///|
test "interrupted installation requires a fresh confirmed record" {
  let zero = Bytes::make(@rescue.SECTOR_BYTES, 0)
  let disk : Map[Int32, Bytes] = Map([])
  disk[0] = media_mbr()
  disk[@rescue.RECEIPT_SECTOR] = b"OLRC-install" + Bytes::make(500, 0)
  disk[@rescue.CONFIRMED_SECTOR] = zero
  assert_eq(
    drive_media(disk, interactive=true),
    (Incomplete, [0, @rescue.RECEIPT_SECTOR, @rescue.CONFIRMED_SECTOR], false),
  )
  disk.remove(@rescue.CONFIRMED_SECTOR)
  assert_eq(drive_media(disk, interactive=true).0, Unreadable)
  disk[@rescue.CONFIRMED_SECTOR] = b"A" + Bytes::make(511, 0)
  disk[@rescue.LAYOUT_SECTOR] = b"OLRCvirt-a64" + Bytes::make(500, 0)
  disk[@rescue.SLOT_A_SECTOR] = media_header()
  assert_eq(drive_media(disk, interactive=true).0, Recognized)
  for
    lba in [
      0,
      @rescue.RECEIPT_SECTOR,
      @rescue.CONFIRMED_SECTOR,
      @rescue.LAYOUT_SECTOR,
      @rescue.SLOT_A_SECTOR,
    ] {
    let before = disk[lba]
    disk.remove(lba)
    assert_eq(drive_media(disk, interactive=true).0, Unreadable)
    disk[lba] = before
  }
}

///|
test "unexpected, missing and short responses cannot become a positive result" {
  let probe = @rescue.MediaProbe::new(interactive=false, full=false)
  probe.sector(1, Some(Bytes::make(@rescue.SECTOR_BYTES, 0)))
  assert_eq(probe.action(), Done(Unreadable))
  let short = @rescue.MediaProbe::new(interactive=false, full=false)
  short.sector(0, Some(b""))
  assert_eq(short.action(), Done(Unreadable))
  let missing = @rescue.MediaProbe::new(interactive=false, full=false)
  missing.sector(0, None)
  assert_eq(missing.action(), Done(Unreadable))
  let unsolicited = @rescue.MediaProbe::new(interactive=false, full=false)
  unsolicited.blank(Some(true))
  assert_eq(unsolicited.action(), Done(Unreadable))
}
