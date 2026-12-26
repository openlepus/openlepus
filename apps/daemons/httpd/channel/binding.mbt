///|
#borrow(address)
extern "C" fn read_binding(fd : Int32, address : FixedArray[Byte]) -> Int32 = "web_current"

///|
fn current(fd : Int32, address : Bytes) -> Bool {
  let record : FixedArray[Byte] = FixedArray::make(16, 0)
  let n = read_binding(fd, record)
  n >= 0 &&
  n < record.length() &&
  same_binding(address, Bytes::from_array(record[:n]))
}
