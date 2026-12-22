///|
pub using @model {type FilesystemSpace}

///|
pub using @filesystems {filesystem_space}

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
  println(@procfiles.local_kernel_text())
}
