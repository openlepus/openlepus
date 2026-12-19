///|
#borrow(path, out)
extern "C" fn space(path : Bytes, out : FixedArray[UInt64]) -> Int32 = "openlepus_diagnostic_space"

///|
#borrow(out)
extern "C" fn kernel_log(out : Bytes, capacity : Int32) -> Int32 = "openlepus_diagnostic_log"

///|
/// Filesystem capacity in bytes, including the amount available to
/// unprivileged users. Path admission is shared with the command interface.
pub(all) struct FilesystemSpace {
  total_bytes : UInt64
  free_bytes : UInt64
  available_bytes : UInt64
}

///|
pub fn filesystem_space(path : String) -> FilesystemSpace raise {
  guard valid_disk_path(path) else { fail("invalid filesystem path") }
  let out : FixedArray[UInt64] = [0UL, 0UL, 0UL]
  let error = space(@utf8.encode(path + "\u0000"), out)
  guard error == 0 else {
    fail("filesystem reading unavailable (errno \{error})")
  }
  { total_bytes: out[0], free_bytes: out[1], available_bytes: out[2], }
}

///|
fn disk_space(path : String) -> Unit raise {
  let result = filesystem_space(path)
  println(table_row(["PATH", "TOTAL_BYTES", "FREE_BYTES", "AVAILABLE_BYTES"]))
  println(
    table_row([
      path,
      result.total_bytes.to_string(),
      result.free_bytes.to_string(),
      result.available_bytes.to_string(),
    ]),
  )
}

///|
fn kernel_messages() -> Unit raise {
  let buffer = Bytes::make(262144, 0)
  let count = kernel_log(buffer, buffer.length())
  guard count >= 0 && count <= buffer.length() else {
    fail("kernel log unavailable (errno \{-count})")
  }
  println(@utf8.decode_lossy(buffer[:count]))
}
