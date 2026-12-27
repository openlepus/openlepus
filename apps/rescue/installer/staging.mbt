///|
extern "C" fn media_open() -> Int32 = "media_open"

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
extern "C" fn begin_check(sector : Int32, size : Int32) -> Int32 = "stream_check"

///|
#borrow(expected)
extern "C" fn readback(expected : Bytes) -> Int32 = "stream_readback"

///|
fn Stream::check_component(
  self : Stream,
  sector : Int32,
  size : Int32,
  expected : Bytes,
) -> Int32 {
  let physical = if COMPACT {
    if sector == 1 {
      131072
    } else {
      229376
    }
  } else {
    sector
  }
  let mut status = begin_check(physical, size)
  while status == 1 {
    (self.pump)()
    status = readback(expected)
  }
  status
}
