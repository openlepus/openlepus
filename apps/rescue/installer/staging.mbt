///|
fn media_open() -> Int32 {
  open_disk(COMPACT)
}

///|
extern "C" fn media_close() -> Unit = "media_close"

///|
#borrow(buf)
extern "C" fn sector(lba : Int32, buf : FixedArray[Byte]) -> Int32 = "media_sector"

///|
#borrow(buf)
extern "C" fn copy(
  offset : Int32,
  buf : FixedArray[Byte],
  size : Int32,
) -> Int32 = "stage_copy"

///|
#borrow(buf)
extern "C" fn hash(
  offset : Int32,
  size : Int32,
  buf : FixedArray[Byte],
) -> Int32 = "stage_hash"

///|
fn digest(start : Int32, size : Int32) -> Bytes {
  let tmp = FixedArray::make(32, b'\x00')
  guard hash(start, size, tmp) == 0 else { return b"" }
  Bytes::from_array(tmp[:])
}

///|
extern "C" fn begin_check() -> Int32 = "stream_check"

///|
extern "C" fn readback(first : Int32, size : Int32) -> Int32 = "stream_readback"

///|
#borrow(out)
extern "C" fn finish_check(out : FixedArray[Byte]) -> Int32 = "stream_digest"

///|
extern "C" fn free_check() -> Unit = "stream_free"

///|
fn Stream::check_component(
  self : Stream,
  sector : Int32,
  size : Int32,
  expected : Bytes,
) -> Int32 {
  guard size > 0 &&
    self.cursor is Some(_) &&
    self.component_sector(sector, size) is Some(physical) else {
    return -1
  }
  let result = begin_check()
  defer free_check()
  guard result == 0 else { return -1 }
  for offset = 0; offset < size; offset = offset + @rescue.BLOCK_BYTES {
    (self.pump)()
    guard readback(
        physical + offset / @rescue.SECTOR_BYTES,
        (size - offset).min(@rescue.BLOCK_BYTES),
      ) ==
      0 else {
      return -1
    }
  }
  let out = FixedArray::make(32, b'\x00')
  guard finish_check(out) == 0 && Bytes::from_array(out[:]) == expected else {
    return -1
  }
  0
}
