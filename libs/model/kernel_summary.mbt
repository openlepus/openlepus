///|
/// A separate selector from readable procfs files. No kernel text crosses HTTP.
pub const KERNEL_KEY = "kernel-summary"

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct KernelCounts {
  levels : Array[Int32]
  unknown : Int32
  link_up : Int32
  link_down : Int32
  oom : Int32
  io_errors : Int32
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum KernelSummary {
  Snapshot(KernelCounts)
  Empty
  Denied
  Unavailable
}

///|
pub fn KernelSummary::decode(body : String) -> KernelSummary raise {
  let result : KernelSummary = @json.from_json(
    @json.parse(body, reject_duplicate_keys=true),
  )
  if result is Snapshot(counts) {
    guard counts.levels.length() == 8 else { fail("invalid severity count") }
    let mut total = 0
    for n in [..counts.levels, counts.unknown] {
      guard n >= 0 && n <= 262144 - total else { fail("invalid line count") }
      total += n
    }
    guard total > 0 else { fail("empty snapshot") }
    for n in [counts.link_up, counts.link_down, counts.oom, counts.io_errors] {
      guard n >= 0 && n <= total else { fail("invalid event count") }
    }
  }
  result
}
