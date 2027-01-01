///|
/// Seconds since boot. Only a recent checkpoint from the same live process
/// can authorize a write. A future stamp is not a measurement of progress.
pub const CONTROL_TIMEOUT_SECONDS : UInt64 = 10UL

///|
pub fn control_current(
  stamp : UInt64,
  now : UInt64,
  same_owner~ : Bool,
) -> Bool where {
  proof_ensure: current => {
    current == (same_owner && stamp <= now && now - stamp < 10UL)
  },
} {
  same_owner && stamp <= now && now - stamp < CONTROL_TIMEOUT_SECONDS
}

///|
/// A local DNS timeout can supply evidence only if the observer ran on time.
pub fn dns_timeout_timely(
  start_ms : Int64,
  now_ms : Int64,
) -> Bool where {
  proof_ensure: accepted => {
    accepted ==
    (
      0L <= start_ms &&
      start_ms <= now_ms &&
      now_ms - start_ms >= 500L &&
      now_ms - start_ms <= 1000L
    )
  },
} {
  if start_ms >= 0L && now_ms >= start_ms {
    let elapsed = now_ms - start_ms
    elapsed >= 500L && elapsed <= 1000L
  } else {
    false
  }
}

///|
/// Both a stopped process and a growing queue require spaced observations.
/// The caller must also establish continuity of the process and evidence.
pub fn dns_watch_interval(
  previous_ms : Int64,
  now_ms : Int64,
) -> Bool where {
  proof_ensure: accepted => {
    accepted ==
    (
      0L <= previous_ms &&
      previous_ms <= now_ms &&
      now_ms - previous_ms >= 2000L &&
      now_ms - previous_ms <= 32000L
    )
  },
} {
  if previous_ms >= 0L && now_ms >= previous_ms {
    let elapsed = now_ms - previous_ms
    elapsed >= 2000L && elapsed <= 32000L
  } else {
    false
  }
}
