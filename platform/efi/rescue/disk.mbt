///|
#borrow(geometry)
extern "C" fn media_probe(geometry : FixedArray[UInt64]) -> Int32 = "media_probe"

///|
extern "C" fn media_acquire() -> Int32 = "media_acquire"

///|
// No event pump or second probe between selection and acquiring the buffer.
fn open_disk(compact : Bool) -> Int32 {
  let geometry = FixedArray::make(3, 0UL)
  let count = media_probe(geometry)
  guard count == 1 else { return count }
  let fits = if compact {
    geometry[1] >= 491519UL
  } else {
    geometry[1] == (@rescue.DIRECT_SECTORS - 1).to_uint64()
  }
  guard fits && geometry[0] == 512UL && geometry[2] <= 4096UL else { return 3 }
  media_acquire()
}
