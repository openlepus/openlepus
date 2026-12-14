///|
// Linux ARM64 and x86-64 use 64-bit off_t. A block device does not
// support the regular-file cursor used by async/fs FileView.
#borrow(path)
extern "C" fn open_disk(path : Bytes, flags : Int32) -> Int32 = "open"

///|
extern "C" fn close_disk(fd : Int32) -> Int32 = "close"

///|
extern "C" fn flush_disk(fd : Int32) -> Int32 = "fsync"

///|
#borrow(buf)
extern "C" fn write_at(
  fd : Int32,
  buf : Bytes,
  size : Int64,
  offset : Int64,
) -> Int64 = "pwrite"

///|
#borrow(buf)
extern "C" fn read_at(
  fd : Int32,
  buf : FixedArray[Byte],
  size : Int64,
  offset : Int64,
) -> Int64 = "pread"

///|
/// One request owns the descriptor and a single bounded readback buffer.
priv struct UpdateDisk {
  fd : Int32
  buffer : FixedArray[Byte]
}

///|
fn UpdateDisk::open(path : String) -> UpdateDisk raise {
  let fd = open_disk(@utf8.encode(path + "\u0000"), 0x80002) // O_CLOEXEC | O_RDWR
  guard fd >= 0 else { fail("system disk unavailable") }
  { fd, buffer: FixedArray::make(@rescue.BLOCK_BYTES, 0), }
}

///|
fn UpdateDisk::close(self : UpdateDisk) -> Unit {
  ignore(close_disk(self.fd))
}

///|
/// The view is valid until the next read. Keep the length check next to the
/// native call, which cannot check the MoonBit array bounds itself.
fn UpdateDisk::read_block(
  self : UpdateDisk,
  offset : Int64,
  size : Int32,
) -> ArrayView[Byte] raise {
  guard offset >= 0L &&
    size > 0 &&
    size <= self.buffer.length() &&
    read_at(self.fd, self.buffer, size.to_int64(), offset) == size.to_int64() else {
    fail("device read")
  }
  self.buffer[:size]
}

///|
/// Small metadata records may need to survive the next read.
fn UpdateDisk::bytes(
  self : UpdateDisk,
  offset : Int64,
  size : Int32,
) -> Bytes raise {
  Bytes::from_array(self.read_block(offset, size))
}

///|
fn UpdateDisk::blocks(
  self : UpdateDisk,
  start : Int64,
  length : Int32,
  consume : (Int32, ArrayView[Byte]) -> Unit raise?,
) -> Unit raise {
  for pos = 0; pos < length; {
    let size = (length - pos).min(self.buffer.length())
    consume(pos, self.read_block(start + pos.to_int64(), size))
    continue pos + size
  }
}

///|
fn UpdateDisk::store(
  self : UpdateDisk,
  offset : Int64,
  data : Bytes,
) -> Unit raise {
  let size = data.length().to_int64()
  guard write_at(self.fd, data, size, offset) == size &&
    flush_disk(self.fd) == 0 else {
    fail("device write")
  }
  self.blocks(offset, data.length(), (pos, block) => {
    for i, byte in block {
      guard byte == data[pos + i] else { fail("device readback") }
    }
  })
}

///|
async fn UpdateDisk::hash(
  self : UpdateDisk,
  start : Int64,
  length : Int32,
) -> Bytes {
  let digest = @sha256.Digest::new()
  for pos = 0; pos < length; {
    let count = (length - pos).min(self.buffer.length())
    let block = self.read_block(start + pos.to_int64(), count)
    hash_slices(count, (lo, hi) => {
      for byte in block[lo:hi] {
        digest.write(byte)
      }
    })
    continue pos + count
  }
  @hex.decode(digest.check_sum())
}
