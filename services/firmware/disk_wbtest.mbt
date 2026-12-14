///|
async test "disk readback covers a partial final block and keeps metadata stable" {
  let dir = @fs.tmpdir(prefix="openlepus-readback")
  defer @fs.remove(dir, recursive=true)
  let path = dir + "/image"
  @fs.write_binary(path, b"test", create_mode=CreateNew)
  let disk = UpdateDisk::open(path)
  defer disk.close()
  let tag = disk.bytes(0L, 4)
  let data = Bytes::makei(2 * 131072 + 23, i => (i % 251).to_byte())
  disk.store(4L, data)
  let reference = @sha256.Digest::new()
  for byte in data {
    reference.write(byte)
  }
  let expected = @hex.decode(reference.check_sum())
  assert_eq(sha(data), expected)
  assert_eq(disk.hash(4L, data.length()), expected)
  assert_eq(tag, b"test")
  assert_eq(disk.bytes(0L, 4), tag)
  assert_eq(disk.bytes(4L + 262144L, 23), data[262144:].to_owned())
  for (offset, size) in [(0L, -1), (0L, 131073), (-1L, 1), (262148L, 24)] {
    try disk.bytes(offset, size) catch {
      _ => ()
    } noraise {
      _ => fail("invalid read size, offset or truncated block accepted")
    }
  }
}

///|
async test "the trial record never replaces the confirmed boot slot" {
  let dir = @fs.tmpdir(prefix="openlepus-slots")
  defer @fs.remove(dir, recursive=true)
  let path = dir + "/image"
  @fs.write_binary(path, Bytes::make(5120, 0), create_mode=CreateNew)
  let disk = UpdateDisk::open(path)
  defer disk.close()
  assert_true(disk.confirmed() is A)
  assert_eq(disk.bytes(4096L, 4), b"AOK!")
  disk.record(Confirmed, B)
  let active = disk.confirmed()
  assert_eq(slot_offset(active), 97L * 1048576L)
  let next = active.other()
  assert_eq(slot_offset(next), 49L * 1048576L)
  disk.record(Trial, next)
  assert_eq(disk.bytes(4608L, 512), b"AOK!" + Bytes::make(508, 0))
  assert_true(disk.confirmed() is B)
}
