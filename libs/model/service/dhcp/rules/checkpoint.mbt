///|
/// One worker iteration owns a checkpoint until it returns or unwinds.
pub(all) enum Checkpoint {
  Save
  Report
  Ready
  Blocked
}

///|
pub(all) enum Completion {
  Synced
  Reported
  Failed
  TimedOut
  Cancelled
  Replaced
  Stale
}

///|
pub fn checkpoint(
  previous_owned : Bool,
  next_owned : Bool,
  changed : Bool,
  counts : Bool,
) -> Checkpoint where {
  proof_ensure: phase => {
    initial(phase, previous_owned && next_owned, changed, counts)
  },
  proof_ensure: phase => {
    safe(
      phase,
      previous_owned && next_owned,
      changed,
      changed || counts,
      false,
      false,
    )
  },
} {
  if !previous_owned || !next_owned {
    Blocked
  } else if changed {
    Save
  } else if counts {
    Report
  } else {
    Ready
  }
}

///|
/// Synced means the directory sync after replacing the primary returned.
/// A late or out-of-order success cannot unblock a retired checkpoint.
pub fn complete(
  phase : Checkpoint,
  event : Completion,
) -> Checkpoint where {
  proof_ensure: next => transition(phase, event, next),
} {
  match (phase, event) {
    (Save, Synced) => Report
    (Report, Reported) => Ready
    _ => Blocked
  }
}

///|
/// After a complete encode, recheck the ticket. Only one fresh encode
/// may follow a stale packet. Transport failure never re-enters this gate.
pub(all) enum Dispatch {
  Send
  Reencode
  Suppress
}

///|
pub fn dispatch(
  cancelled : Bool,
  current : Bool,
  first : Bool,
) -> Dispatch where {
  proof_ensure: action => decision(action, cancelled, current, first),
} {
  if cancelled {
    Suppress
  } else if current {
    Send
  } else if first {
    Reencode
  } else {
    Suppress
  }
}
