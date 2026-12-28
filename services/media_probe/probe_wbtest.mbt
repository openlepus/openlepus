///|
#borrow(path)
extern "C" fn fixture_open(path : Bytes, flags : Int32) -> Int32 = "open"

///|
extern "C" fn fixture_truncate(fd : Int32, size : Int64) -> Int32 = "ftruncate"

///|
#borrow(data)
extern "C" fn fixture_write(
  fd : Int32,
  data : Bytes,
  len : Int64,
  offset : Int64,
) -> Int64 = "pwrite"

///|
extern "C" fn fixture_seek(fd : Int32, offset : Int64, origin : Int32) -> Int64 = "lseek"

///|
fn open_fixture(path : String, flags : Int32) -> Int32 {
  fixture_open(@utf8.encode(path + "\u0000"), flags)
}

///|
fn write_fixture(fd : Int32, lba : Int32, data : Bytes) -> Unit raise {
  let size = data.length().to_int64()
  guard fixture_write(fd, data, size, lba.to_int64() * 512L) == size else {
    fail("fixture write")
  }
}

///|
fn mbr_fixture() -> Bytes {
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
async test "Linux reads a disposable blank image without changing its offset" {
  let root = @fs.tmpdir(prefix="openlepus-probe-blank-")
  defer @fs.remove(root, recursive=true)
  let path = root + "/disk"
  @fs.write_binary(path, b"", create_mode=CreateNew)
  let writer = open_fixture(path, 2) // O_RDWR
  guard writer >= 0 && fixture_truncate(writer, 145L * 1024L * 1024L) == 0 else {
    fail("fixture creation")
  }
  defer ignore(@linux.close_fd(writer))
  let reader = open_fixture(path, 0) // O_RDONLY
  guard reader >= 0 else { fail("fixture read-only open") }
  defer ignore(@linux.close_fd(reader))
  assert_eq(fixture_seek(reader, 23L, 0), 23L)
  let disk = @fs.open(path, mode=ReadOnly)
  defer disk.close()
  assert_eq(sample(disk), Unverified)
  assert_eq(inspect(reader), Unverified)
  let scheduled = Ref(false)
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      @async.pause()
      scheduled.val = true
    })
    assert_eq(inspect(reader, full=true), Blank)
    assert_true(scheduled.val)
  })
  assert_eq(fixture_seek(reader, 0L, 1), 23L)
  // A nonzero byte outside the sample is detected by the full scan only.
  assert_eq(fixture_write(writer, b"x", 1L, 12345L), 1L)
  assert_eq(inspect(reader), Unverified)
  assert_eq(inspect(reader, full=true), Unsupported)
}

///|
async test "Linux observes the same recognized, damaged and interrupted layouts" {
  let root = @fs.tmpdir(prefix="openlepus-probe-layout-")
  defer @fs.remove(root, recursive=true)
  let path = root + "/disk"
  @fs.write_binary(path, b"", create_mode=CreateNew)
  let writer = open_fixture(path, 2)
  guard writer >= 0 && fixture_truncate(writer, 145L * 1024L * 1024L) == 0 else {
    fail("fixture creation")
  }
  defer ignore(@linux.close_fd(writer))
  write_fixture(writer, 0, mbr_fixture())
  write_fixture(
    writer,
    @rescue.LAYOUT_SECTOR,
    b"OLRCvirt-a64" + Bytes::make(500, 0),
  )
  let reader = open_fixture(path, 0)
  guard reader >= 0 else { fail("fixture read-only open") }
  defer ignore(@linux.close_fd(reader))
  let disk = @fs.open(path, mode=ReadOnly)
  defer disk.close()
  assert_eq(sample(disk), Damaged)
  assert_eq(inspect(reader), Damaged)
  let header = b"OLST\x00\x02\x00\x00\x00\x02\x00\x00virt-a64" +
    Bytes::make(492, 0)
  write_fixture(writer, @rescue.SLOT_B_SECTOR, header)
  assert_eq(inspect(reader), Recognized)
  write_fixture(
    writer,
    @rescue.RECEIPT_SECTOR,
    b"OLRC-install" + Bytes::make(500, 0),
  )
  assert_eq(sample(disk), Incomplete)
  assert_eq(inspect(reader, interactive=true), Incomplete)
  write_fixture(writer, @rescue.CONFIRMED_SECTOR, b"A" + Bytes::make(511, 0))
  assert_eq(sample(disk), Recognized)
  assert_eq(inspect(reader, interactive=true), Recognized)
}

///|
async test "Linux rejects untrusted descriptor types, sizes and write access" {
  assert_eq(inspect(-1), Unreadable)
  let root = @fs.tmpdir(prefix="openlepus-probe-invalid-")
  defer @fs.remove(root, recursive=true)
  let path = root + "/disk"
  @fs.write_binary(path, b"short", create_mode=CreateNew)
  let writer = open_fixture(path, 2)
  let reader = open_fixture(path, 0)
  guard writer >= 0 && reader >= 0 else { fail("fixture open") }
  defer ignore(@linux.close_fd(writer))
  defer ignore(@linux.close_fd(reader))
  assert_eq(inspect(writer), Unreadable)
  assert_eq(inspect(reader), Unsupported)
  // A device may shrink after the size check. Reject a partial sector at EOF.
  let sector = FixedArray::make(512, b'\x00')
  assert_eq(read_at(reader, sector, 512, 0L), -1)
  assert_eq(fixture_seek(reader, 0L, 1), 0L)
  let path_only = open_fixture(path, 0x200000) // O_PATH
  guard path_only >= 0 else { fail("fixture path-only open") }
  defer ignore(@linux.close_fd(path_only))
  assert_eq(inspect(path_only), Unreadable)
  let null = open_fixture("/dev/null", 0)
  guard null >= 0 else { fail("open /dev/null") }
  defer ignore(@linux.close_fd(null))
  assert_eq(inspect(null), Unsupported)
}
