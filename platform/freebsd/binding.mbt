///|
extern "C" fn register_worker() -> Int32 = "web_register"

///|
fn register(address : Bytes) -> Int32 {
  guard address == b"vtnet0" else { return -1 }
  register_worker()
}

///|
#borrow(name, pair)
extern "C" fn snapshot(name : Bytes, pair : FixedArray[UInt32]) -> Int32 = "lan_snapshot"

///|
extern "C" fn worker_peer(fd : Int32) -> Bool = "web_worker_peer"

///|
pub fn lan_ip(n : Int32) -> String {
  "10." + (41 + n).to_string() + ".0.1"
}

///|
fn classify(count : Int32, address : UInt32, mask : UInt32) -> Int32 {
  if count == 0 {
    return 0
  }
  guard count == 1 && mask == 0xffffff00U else { return -1 }
  for n in 1..<=3 {
    if address == (0x0a000001U | ((41 + n).reinterpret_as_uint() << 16)) {
      return n
    }
  }
  -1
}

///|
/// A missing address is distinct from ambiguous or unsupported configuration.
pub fn lan_read() -> Int32 {
  let pair : FixedArray[UInt32] = [0, 0]
  let count = snapshot(b"vtnet0\x00", pair)
  classify(count, pair[0], pair[1])
}

///|
fn current(fd : Int32, address : Bytes) -> Bool {
  let n = lan_read()
  n > 0 && same_binding(address, @utf8.encode(lan_ip(n))) && worker_peer(fd)
}
