///|
fn c_string(value : String) -> Bytes {
  @utf8.encode(value + "\u0000")
}

///|
extern "C" fn parent_pid() -> Int32 = "getppid"

///|
#borrow(buf)
extern "C" fn read_layout(buf : FixedArray[Byte], size : Int32) -> Int32 = "lepus_role_layout"

///|
fn read_command(pid : Int32, buf : FixedArray[Byte], size : Int32) -> Int32 {
  read_role_file(c_string("/proc/\{pid}/cmdline"), buf, size)
}

///|
#borrow(path, buf)
extern "C" fn read_role_file(
  path : Bytes,
  buf : FixedArray[Byte],
  size : Int32,
) -> Int32 = "lepus_role_command"

///|
#borrow(expected, image, info)
extern "C" fn read_image(
  pid : Int32,
  expected : Bytes,
  image : FixedArray[Byte],
  info : FixedArray[UInt32],
) -> Int32 = "lepus_role_image"

///|
fn trusted_image(
  expected : Bytes,
  image : Bytes,
  uid : UInt32,
  mode : UInt32,
) -> Bool {
  uid == 0U &&
  (mode & 0o022U) == 0U &&
  image.length() > 0 &&
  image.length() < 128 &&
  image + b"\x00" == expected
}

///|
fn matches_image(pid : Int32, expected : Bytes) -> Bool {
  let image : FixedArray[Byte] = FixedArray::make(128, 0)
  let info : FixedArray[UInt32] = [0, 0]
  let n = read_image(pid, expected, image, info)
  n > 0 &&
  n < image.length() &&
  trusted_image(expected, Bytes::from_array(image[:n]), info[0], info[1])
}

///|
#borrow(path)
extern "C" fn acquire(path : Bytes) -> Int32 = "lepus_role_lock"

///|
extern "C" fn restricted_root() -> Bool = "lepus_restricted_root"

///|
extern "C" fn follow_parent(parent : Int32) -> Bool = "lepus_follow_parent"

///|
fn follow_controller(parent : Int32) -> Bool {
  parent > 1 && restricted_root() && follow_parent(parent)
}

///|
extern "C" fn restrict_worker(uid : Int32, gid : Int32, parent : Int32) -> Bool = "lepus_restrict_worker"

///|
/// Read the small Linux identity records on tmpfs and procfs without a
/// thread-pool round trip per open, read and close. Never use this for
/// persistent data. A full buffer may be a prefix, so reject it.
pub fn worker_stat(pidfile : String) -> (Int32, String)? {
  fn record(path : String, bound : Int32) -> String? {
    guard !path.contains("\u0000") else { return None }
    let buf : FixedArray[Byte] = FixedArray::make(bound, 0)
    let n = read_role_file(c_string(path), buf, bound)
    guard n > 0 && n < bound else { return None }
    Some(@utf8.decode(Bytes::from_array(buf[:n]))) catch {
      _ => None
    }
  }
  guard record(pidfile, 32) is Some(text) else { return None }
  let pid = @string.parse_int(text.trim(), radix=10) catch { _ => return None }
  guard pid > 1 && record("/proc/\{pid}/stat", 4096) is Some(stat) else {
    return None
  }
  Some((pid, stat))
}
