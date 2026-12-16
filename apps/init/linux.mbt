///|
extern "C" fn getpid() -> Int32 = "getpid"

///|
#borrow(name)
extern "C" fn sethostname(name : Bytes, length : Int64) -> Int32 = "sethostname"

///|
extern "C" fn console() -> Int32 = "openlepus_console"

///|
extern "C" fn loopback_up() -> Int32 = "openlepus_loopback_up"

///|
#borrow(buf)
extern "C" fn read_input(
  buf : FixedArray[Byte],
  timeout_ms : Int32,
  serial : Bool,
  inbox : Int32,
) -> Int32 = "openlepus_input"

///|
#borrow(path)
extern "C" fn open_readonly(path : Bytes) -> Int32 = "openlepus_open_readonly"

///|
#borrow(path)
extern "C" fn create_file(path : Bytes, mode : Int32) -> Int32 = "creat"

///|
#borrow(data)
extern "C" fn write_file(fd : Int32, data : Bytes, size : Int64) -> Int64 = "write"

///|
#borrow(src, dst)
extern "C" fn rename_file(src : Bytes, dst : Bytes) -> Int32 = "rename"

///|
#borrow(buf)
extern "C" fn read_fd(
  fd : Int32,
  buf : FixedArray[Byte],
  count : UInt64,
) -> Int64 = "read"

///|
extern "C" fn close_fd(fd : Int32) -> Int32 = "close"

///|
fn read_proc(path : Bytes, buf : FixedArray[Byte]) -> Int32 {
  let fd = open_readonly(path)
  guard fd >= 0 else { return -1 }
  defer ignore(close_fd(fd))
  read_fd(fd, buf, buf.length().to_uint64()).to_int()
}

///|
#borrow(path, role)
extern "C" fn spawn(
  path : Bytes,
  role : Bytes,
  no_new_privs : Bool,
  sender : Int32,
) -> Int32 = "openlepus_spawn"

///|
/// An empty table is valid only before mounting procfs. Never infer that
/// a target is free from a short read or a truncated mount table.
fn mount_table(initial~ : Bool) -> String raise {
  let fd = open_readonly(b"/proc/self/mounts\x00")
  if initial && fd == -2 {
    return ""
  } // ENOENT
  guard fd >= 0 else { fail("mount table errno=\{-fd}") }
  defer ignore(close_fd(fd))
  let buf = FixedArray::make(4096, b'\x00')
  let data : Array[Byte] = []
  for ;; {
    let n = read_fd(fd, buf, buf.length().to_uint64()).to_int()
    if n == 0 {
      break
    }
    guard n > 0 && data.length() + n <= 65536 else {
      fail("cannot read mount table")
    }
    data.append(buf[:n])
  }
  guard data.last() == Some(b'\n') else { fail("incomplete mount table") }
  @utf8.decode_lossy(Bytes::from_array(data))
}

///|
#borrow(status)
extern "C" fn reap(status : FixedArray[Int32]) -> Int32 = "openlepus_reap"

///|
// Linux x86-64 and ARM64 use two 64-bit longs for struct timespec.
#borrow(ts)
extern "C" fn clock_gettime(clock : Int32, ts : FixedArray[Int64]) -> Int32 = "clock_gettime"

///|
fn monotonic_ms() -> Int64 {
  let ts : FixedArray[Int64] = [0L, 0L]
  if clock_gettime(1, ts) != 0 {
    halt("CLOCK_MONOTONIC unavailable")
  }
  ts[0] * 1000L + ts[1] / 1000000L
}

///|
extern "C" fn sync_filesystems() -> Unit = "sync"

///|
extern "C" fn power(reboot : Bool) -> Int32 = "openlepus_power"

///|
extern "C" fn pause() -> Int32 = "pause"
