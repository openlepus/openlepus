///|
#borrow(address)
extern "C" fn publish_record(address : Bytes, length : Int32) -> Int32 = "web_register"

///|
fn register(address : Bytes) -> Int32 {
  guard address.length() is (1..<=15) && address.find(b"\x00"[:]) is None else {
    return -1
  }
  publish_record(address, address.length())
}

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
