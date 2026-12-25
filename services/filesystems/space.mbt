///|
#borrow(path, out)
extern "C" fn space(
  path : Bytes,
  volume : Int32,
  out : FixedArray[UInt64],
) -> Int32 = "openlepus_diagnostic_space"

///|
pub fn valid_disk_path(path : String) -> Bool {
  path.has_prefix("/") &&
  path.length() <= 4096 &&
  !path.iter().any(c => c < ' ' || c == '\u007f')
}

///|
fn read_space(path : String, volume~ : Bool) -> @model.FilesystemSpace raise {
  guard valid_disk_path(path) else { fail("invalid filesystem path") }
  let out : FixedArray[UInt64] = [0UL, 0UL, 0UL, 0UL]
  let error = space(
    @utf8.encode(path + "\u0000"),
    if volume {
      1
    } else {
      0
    },
    out,
  )
  guard error == 0 else {
    fail("filesystem reading unavailable (errno \{error})")
  }
  block_space(out[0], out[1], out[2], out[3])
}

///|
fn block_space(
  total : UInt64,
  free : UInt64,
  available : UInt64,
  unit : UInt64,
) -> @model.FilesystemSpace raise {
  if unit != 0UL {
    let limit = 0xffffffffffffffffUL / unit
    guard total <= limit && free <= limit && available <= limit else {
      fail("filesystem reading unavailable (errno 75)")
    }
  }
  {
    total_bytes: total * unit,
    free_bytes: free * unit,
    available_bytes: available * unit,
  }
}

///|
pub fn filesystem_space(path : String) -> @model.FilesystemSpace raise {
  read_space(path, volume=false)
}

///|
pub fn snapshot() -> @model.Filesystems {
  fn sample(path : String) {
    Some(read_space(path, volume=path != "/")) catch {
      _ => None
    }
  }
  { root: sample("/"), state: sample("/state"), data: sample("/data"), }
}
