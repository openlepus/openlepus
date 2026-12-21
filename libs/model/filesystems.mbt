///|
pub const FILESYSTEMS_PATH : String = "/api/v1/filesystems"

///|
/// Free includes blocks reserved for privileged users.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct FilesystemSpace {
  total_bytes : UInt64
  free_bytes : UInt64
  available_bytes : UInt64
}

///|
/// Mounted volumes are sampled independently. Omission means unavailable.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct Filesystems {
  root : FilesystemSpace?
  state : FilesystemSpace?
  data : FilesystemSpace?
}

///|
pub fn Filesystems::decode(body : String) -> Filesystems raise {
  let sample : Filesystems = @json.from_json(
    @json.parse(body, reject_duplicate_keys=true),
  )
  for value in [sample.root, sample.state, sample.data] {
    if value is Some(row) {
      guard row.available_bytes <= row.free_bytes &&
        row.free_bytes <= row.total_bytes else {
        fail("inconsistent filesystem counters")
      }
    }
  }
  sample
}
