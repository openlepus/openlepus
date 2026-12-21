///|
/// A producer with no baseline or with restored controller authority
/// must publish the device clock and all other selected topics together.
pub fn needs_snapshot(
  baseline : Bool,
  restored : Bool,
) -> Bool where {
  proof_ensure: full => full == full_reading(baseline, restored),
} {
  !baseline || restored
}

///|
/// The sequence may reach UInt64::MAX but cannot wrap within a subscription.
pub fn next_revision(
  previous : UInt64,
  incoming : UInt64,
) -> Bool where {
  proof_ensure: ok => ok == consecutive(previous, incoming),
} {
  incoming > previous && incoming - previous == 1UL
}

///|
/// These decisions can only consume data or request another observation.
/// The caller checks the session first and topic coverage after merging.
#derive(Eq, Debug)
pub(all) enum ReadingPlan {
  Reconnect
  Refresh
  Replace
  Merge
}

///|
pub fn reading_plan(
  snapshot~ : Bool,
  baseline~ : Bool,
  restored~ : Bool,
) -> ReadingPlan where {
  proof_ensure: result => reading_step(snapshot, baseline, restored, result),
} {
  if snapshot {
    Replace
  } else if !baseline {
    Reconnect
  } else if needs_snapshot(baseline, restored) {
    Refresh
  } else {
    Merge
  }
}

///|
/// The caller already has a complete reading and no maintenance in progress.
/// Storage restrictions can only narrow a current controller's authority.
/// Individual actions still have their own trial and device checks.
#derive(Eq, Debug)
pub(all) enum ControlScope {
  ReadOnly
  RetryOnly
  Current
}

///|
pub fn control_scope(
  current : Bool,
  restricted : Bool,
) -> ControlScope where {
  proof_ensure: result => {
    match result {
      ReadOnly => !current
      RetryOnly => current && restricted
      Current => current && !restricted
    }
  },
} {
  if !current {
    ReadOnly
  } else if restricted {
    RetryOnly
  } else {
    Current
  }
}
