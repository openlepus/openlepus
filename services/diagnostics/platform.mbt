///|
pub using @model {type FilesystemSpace}

///|
pub using @filesystems {filesystem_space}

///|
#borrow(out)
extern "C" fn kernel_log(out : Bytes, capacity : Int32) -> Int32 = "openlepus_diagnostic_log"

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
