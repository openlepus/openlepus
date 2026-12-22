///|
/// The controller selects and mounts the device. Match the descriptor to
/// the single ext4 root mounted at /state, independent of its source name.
pub fn state_writable(
  fdinfo : String,
  mounts : String,
  device? : (String, String),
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
      right.split(" ").to_array() is ["ext4", source, options] &&
      (device is None || device == Some((source.to_owned(), devno.to_owned()))) else {
      fail("unexpected state mount")
    }
    result = Some(
      flags.split(",").contains("rw") && options.split(",").contains("rw"),
    )
  }
  guard result is Some(writable) else { fail("missing state mount") }
  writable
}
