///|
#borrow(name)
extern "C" fn sethostname(name : Bytes, length : Int64) -> Int32 = "sethostname"

///|
extern "C" fn console(log_only : Bool) -> Int32 = "openlepus_console"

///|
extern "C" fn loopback_up() -> Int32 = "openlepus_loopback_up"

///|
#borrow(buf)
extern "C" fn read_input(
  buf : FixedArray[Byte],
  timeout_ms : Int32,
  serial : Bool,
  inbox : Int32,
  control : Int32,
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
fn read_proc(path : Bytes, buf : FixedArray[Byte]) -> Int32 {
  let fd = open_readonly(path)
  guard fd >= 0 else { return -1 }
  defer ignore(@linux.close_fd(fd))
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
  defer ignore(@linux.close_fd(fd))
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
extern "C" fn waitpid(
  pid : Int32,
  status : FixedArray[Int32],
  options : Int32,
) -> Int32 = "waitpid"

///|
fn reap(status : FixedArray[Int32]) -> Int32 {
  for ;; {
    let pid = waitpid(-1, status, 1) // WNOHANG
    if pid >= 0 {
      return pid
    }
    match @linux.last_errno() {
      4 => continue // EINTR
      10 => return 0 // ECHILD
      err => return -err
    }
  }
}

///|
fn monotonic_ms() -> Int64 {
  @linux.Monotonic.milliseconds() catch {
    _ => halt("CLOCK_MONOTONIC unavailable")
  }
}

///|
extern "C" fn sync_filesystems() -> Unit = "sync"

///|
extern "C" fn reboot(command : Int32) -> Int32 = "reboot"

///|
const RB_AUTOBOOT = 0x01234567

///|
const RB_POWER_OFF = 0x4321fedc

///|
extern "C" fn pause() -> Int32 = "pause"

///|
#borrow(body)
extern "C" fn publish_context(body : Bytes, size : UInt64) -> Int32 = "openlepus_console_context"

///|
fn context_bytes(get : (String) -> String?) -> Bytes? {
  let body = StringBuilder()
  for name in @linux.console_keys() {
    if get(name) is Some(value) {
      guard @utf8.encode(value).length() <= 256 &&
        !value.contains_any(chars="\n\r\u0000") else {
        return None
      }
      body.write_string("\{name}=\{value}\n")
    }
  }
  Some(@utf8.encode(body.to_string()))
}

///|
fn console_context() -> Int32 {
  guard context_bytes(@env.get_env_var) is Some(body) else { return 22 }
  publish_context(body, body.length().to_uint64())
}
