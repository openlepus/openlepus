///|
/// The controller selects and mounts the device. Match the descriptor to
/// the single expected root at /state. Only Live permits a restricted tmpfs.
pub fn state_writable(
  fdinfo : String,
  mounts : String,
  device? : (String, String),
  live~ : Bool = false,
) -> Bool raise {
  let mut id = None
  for line in fdinfo.split("\n") {
    if line.has_prefix("mnt_id:") {
      id = Some(line[7:].trim().to_owned())
    }
  }
  let mut result = None
  for row in mounts.split("\n") {
    guard row.split(" - ").to_array() is [left, right] &&
      left.split(" ").to_array() is [mount, _, devno, root, "/state", flags, ..] else {
      continue
    }
    guard result is None &&
      id == Some(mount.to_owned()) &&
      root == "/" &&
      right.split(" ").to_array() is [kind, source, options] &&
      (if live {
        device is None &&
        kind == "tmpfs" &&
        source == "openlepus-live" &&
        live_flags(flags.split(",").to_array())
      } else {
        kind == "ext4" &&
        (
          device is None ||
          device == Some((source.to_owned(), devno.to_owned()))
        )
      }) else {
      fail("unexpected state mount")
    }
    result = Some(
      flags.split(",").contains("rw") && options.split(",").contains("rw"),
    )
  }
  guard result is Some(writable) else { fail("missing state mount") }
  writable
}

///|
#borrow(path, out)
extern "C" fn run_ctime(path : Bytes, out : FixedArray[Int64]) -> Int32 = "openlepus_run_ctime"

///|
/// Only for the controller's regular files on local /run tmpfs.
pub fn runtime_ctime(path : String) -> (Int64, Int32) raise {
  let ts : FixedArray[Int64] = [0L, 0L]
  guard !path.contains("\u0000") &&
    run_ctime(@utf8.encode(path + "\u0000"), ts) == 0 else {
    fail("runtime record unavailable")
  }
  (ts[0], ts[1].to_int())
}

///|
#borrow(path, tmp, data)
extern "C" fn publish_runtime(
  path : Bytes,
  tmp : Bytes,
  data : Bytes,
  size : Int32,
) -> Int32 = "openlepus_publish_runtime"

///|
/// Single writer, private local tmpfs only. False requests directory
/// creation. A short write or any other failure leaves the old report.
pub fn publish_runtime_report(path : String, body : String) -> Bool raise {
  let bytes = @utf8.encode(body)
  guard !path.contains("\u0000") && bytes.length() is (1..<=4096) else {
    fail("invalid runtime report")
  }
  match
    publish_runtime(
      @utf8.encode(path + "\u0000"),
      @utf8.encode(path + ".tmp\u0000"),
      bytes,
      bytes.length(),
    ) {
    0 => true
    2 => false // ENOENT
    _ => fail("runtime publication failed")
  }
}
