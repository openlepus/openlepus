///|
pub extern "C" fn start() -> Int32 = "guest_start"

///|
/// Both guests timestamp events on the same boot clock, in microseconds.
pub extern "C" fn now() -> Int64 = "boot_us"

///|
pub extern "C" fn self() -> Int32 = "getpid"

///|
extern "C" fn usleep(us : UInt32) -> Int32 = "usleep"

///|
pub fn sleep_us(us : UInt32) -> Unit {
  ignore(usleep(us))
}

///|
#borrow(buf)
extern "C" fn collect(buf : Bytes, cap : Int32, pid : Int32) -> Int32 = "guest_pids"

///|
/// Refuse to produce a partial census if the guest exceeds the sampling budget.
pub fn pids(pid~ : Int32 = 0) -> Array[Int32] raise {
  // Space for 4096 decimal PIDs plus nonprocess entries in procfs.
  let buf = Bytes::make(65536, 0)
  let n = collect(buf, buf.length(), pid)
  guard n >= 0 else { fail("cannot enumerate guest processes") }
  let result = []
  let mut pid = 0
  for b in buf[:n] {
    match b {
      0 => {
        if pid > 0 {
          guard result.length() < 4096 else { fail("too many guest processes") }
          result.push(pid)
        }
        pid = 0
      }
      b'0'..<=b'9' if pid >= 0 => {
        let digit = b.to_int() - 48
        guard pid <= (2147483647 - digit) / 10 else { fail("invalid PID") }
        pid = pid * 10 + digit
      }
      _ => pid = -1
    }
  }
  result
}

///|
#borrow(name, buf)
extern "C" fn info(name : Bytes, buf : FixedArray[UInt64]) -> Int64 = "guest_stat"

///|
pub fn inode(path : String) -> (UInt64, UInt64)? {
  let buf = FixedArray::make(2, 0UL)
  guard info(cstr(path), buf) >= 0 else { return None }
  Some((buf[0], buf[1]))
}

///|
pub fn file_size(path : String) -> Int64 {
  info(cstr(path), FixedArray::make(2, 0UL))
}

///|
#borrow(name, buf)
extern "C" fn load(name : Bytes, buf : FixedArray[Byte], cap : Int32) -> Int32 = "guest_read"

///|
#borrow(name, buf)
extern "C" fn readlink(
  name : Bytes,
  buf : FixedArray[Byte],
  cap : Int64,
) -> Int64 = "readlink"

///|
fn cstr(name : String) -> Bytes {
  @utf8.encode(name + "\u0000")
}

///|
pub fn exe(pid : Int32) -> String? {
  let buf = FixedArray::make(192, b'\x00')
  let n = readlink(cstr(path(pid, "exe")), buf, buf.length().to_int64()).to_int()
  guard n > 0 && n < buf.length() else { return None }
  Some(@utf8.decode_lossy(Bytes::from_array(buf[:n])))
}

///|
pub fn read(path : String, limit : Int32) -> Bytes? {
  let buf = FixedArray::make(limit, b'\x00')
  let n = load(cstr(path), buf, limit)
  if n < 0 {
    None
  } else {
    Some(Bytes::from_array(buf[:n]))
  }
}

///|
pub fn text(path : String, limit : Int32) -> String? {
  read(path, limit).map(bytes => @utf8.decode_lossy(bytes))
}

///|
/// A missing PID is allowed for combined services. Any malformed file fails.
pub fn pidfile(path : String) -> Int32 {
  let buf = FixedArray::make(12, b'\x00')
  let n = load(cstr(path), buf, buf.length())
  if n == -2 {
    return 0
  } // ENOENT
  guard n > 0 && buf[0] is (b'1'..<=b'9') else { return -1 }
  let end = if buf[n - 1] == b'\n' { n - 1 } else { n }
  let digits = buf[:end]
  guard digits.iter().all(b => b is (b'0'..<=b'9')) else { return -1 }
  let value = @string.parse_int(
    @utf8.decode_lossy(Bytes::from_array(digits)),
    radix=10,
  ) catch {
    _ => -1
  }
  if value > 1 {
    value
  } else {
    -1
  }
}
