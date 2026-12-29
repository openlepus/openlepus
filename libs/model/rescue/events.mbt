///|
/// Public one-shot event used when Rescue hands off to the installed router.
pub const READY_PATH = "/api/v1/ready"

///|
/// One public recovery snapshot per SSE event. Sending the entire small value
/// also handles reconnection, without retaining a journal in pre-boot memory.
pub const EVENTS_PATH : Bytes = b"/events"

///|
#derive(Eq, Debug)
pub(all) enum Stage {
  Idle
  Checking
  Receiving
  Writing(percent~ : Int32)
  Verifying
  Activating
  Restarting
  Interrupted
  Rejected
  WrongDisk
  Failed
}

///|
pub fn Stage::busy(self : Stage) -> Bool {
  match self {
    Idle | Interrupted | Rejected | WrongDisk | Failed => false
    Checking | Receiving | Writing(..) | Verifying | Activating | Restarting =>
      true
  }
}

///|
#derive(Eq, Debug)
pub(all) struct Observation {
  media : Media
  stage : Stage
}

///|
/// Coalesce repeated progress. An explicit media check always publishes
/// a fresh observation, even if it confirms the previous diagnosis.
pub fn Observation::advance(
  self : Observation,
  stage : Stage,
  media : Media?,
) -> Observation? {
  if media is None && self.stage == stage {
    None
  } else {
    Some({ media: media.unwrap_or(self.media), stage, })
  }
}

///|
pub fn Media::all() -> Array[Media] {
  [
    Unavailable,
    Missing,
    Unverified,
    Blank,
    Incomplete,
    Unsupported,
    Damaged,
    Recognized,
    Unreadable,
    Multiple,
  ]
}

///|
pub fn Stage::code(self : Stage) -> String {
  match self {
    Idle => "idle"
    Checking => "checking"
    Receiving => "receiving"
    Writing(..) => "writing"
    Verifying => "verifying"
    Activating => "activating"
    Restarting => UPDATE_RESTARTING
    Interrupted => "interrupted"
    Rejected => UPDATE_INVALID
    WrongDisk => "wrong_disk"
    Failed => UPDATE_FAILED
  }
}

///|
pub fn Observation::encode(self : Observation) -> String {
  let state = self.media.code() + " " + self.stage.code()
  if self.stage is Writing(percent~) {
    state + " " + percent.to_string()
  } else {
    state
  }
}

///|
pub fn Observation::parse(data : String) -> Observation? {
  guard data.split_once(" ") is Some((key, value)) else { return None }
  guard Media::all().iter().find_first(m => m.code()[:] == key) is Some(media) else {
    return None
  }
  let phases : Array[Stage] = [
    Idle,
    Checking,
    Receiving,
    Verifying,
    Activating,
    Restarting,
    Interrupted,
    Rejected,
    WrongDisk,
    Failed,
  ]
  if phases.iter().find_first(phase => phase.code()[:] == value) is Some(stage) {
    return Some({ media, stage, })
  }
  guard value.split_once(" ") is Some((name, digits)) &&
    name == Stage::Writing(percent=0).code()[:] &&
    digits.length() > 0 &&
    digits.length() <= 3 else {
    return None
  }
  let mut percent = 0
  for ch in digits {
    guard ch.is_ascii_digit() else { return None }
    percent = percent * 10 + ch.to_int() - '0'.to_int()
  }
  guard percent <= 100 else { return None }
  Some({ media, stage: Writing(percent~), })
}

///|
/// Both firmware writers report in five-percent steps. Multiply in 64 bits
/// because valid image sizes can exceed Int32::MAX_VALUE / 100.
pub fn write_percent(written : Int32, total : Int32) -> Int32 {
  let steps = 20L
  let step = written.to_int64() * steps / total.to_int64()
  (step * 100L / steps).to_int()
}
