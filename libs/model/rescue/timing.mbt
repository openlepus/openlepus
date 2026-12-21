///|
/// One pass through the firmware pump. A closed request still needs a turn
/// so that the server can release its parser and any pending upload.
#derive(Eq, Debug)
pub(all) enum Poll {
  Wait
  Ready
  Expired
}

///|
/// The pump retires an expired peer even if work became ready on this turn.
/// Each protocol owns its clocks, readiness signals and cleanup.
fn poll_turn(
  expired : Bool,
  ready : Bool,
) -> Poll where {
  proof_ensure: action => {
    match action {
      Expired => expired
      Ready => !expired && ready
      Wait => !expired && !ready
    }
  },
} {
  if expired {
    Expired
  } else if ready {
    Ready
  } else {
    Wait
  }
}

///|
/// Both elapsed times use wrapping millisecond differences. A slow sender
/// cannot extend the absolute limit by dribbling in another header byte.
pub fn request_poll(
  age_ms : UInt32,
  idle_ms : UInt32,
  upload~ : Bool,
  ready~ : Bool,
) -> Poll where {
  proof_ensure: result => {
    match result {
      Expired => age_ms >= (if upload { 120000U } else { 8000U })
      Ready =>
        age_ms < (if upload { 120000U } else { 8000U }) &&
        (ready || idle_ms >= 3500U)
      Wait =>
        age_ms < (if upload { 120000U } else { 8000U }) &&
        !ready &&
        idle_ms < 3500U
    }
  },
} {
  let limit = if upload { 120000U } else { 8000U }
  poll_turn(age_ms >= limit, ready || idle_ms >= 3500U)
}

///|
/// Unacknowledged data never queues another event. Retry only the latest
/// observation and give a stalled reader three heartbeat intervals.
pub fn event_poll(
  elapsed_ms : UInt32,
  pending~ : Bool,
) -> Poll where {
  proof_ensure: result => {
    match result {
      Expired => elapsed_ms >= 15000U
      Ready => elapsed_ms < 15000U && (pending || elapsed_ms >= 5000U)
      Wait => !pending && elapsed_ms < 5000U
    }
  },
} {
  let heartbeat = 5000U
  poll_turn(elapsed_ms >= 3U * heartbeat, pending || elapsed_ms >= heartbeat)
}

///|
/// A partial DNS frame has its own absolute deadline even behind a complete
/// query. An unacknowledged reply blocks further writes on this peer.
/// A ready peer can drain a complete query or close after a remote FIN.
pub fn dns_poll(
  partial_ms : UInt32,
  idle_ms : UInt32,
  partial~ : Bool,
  complete~ : Bool,
  pending~ : Bool,
  ended~ : Bool,
) -> Poll {
  dns_decision(partial_ms, idle_ms, partial, complete, pending, ended)
}

///|
/// Keep the public label `partial`. It is a WhyML keyword, so the
/// verified function receives that flag as `has_partial`.
fn dns_decision(
  partial_ms : UInt32,
  idle_ms : UInt32,
  has_partial : Bool,
  complete : Bool,
  pending : Bool,
  ended : Bool,
) -> Poll where {
  proof_ensure: result => {
    match result {
      Expired =>
        (has_partial && partial_ms >= 2000U) ||
        (idle_ms >= 3000U && (pending || (!has_partial && !complete)))
      Ready =>
        !pending &&
        (complete || ended) &&
        (!has_partial || partial_ms < 2000U) &&
        (has_partial || complete || idle_ms < 3000U)
      Wait =>
        (pending || (!complete && !ended)) &&
        (!has_partial || partial_ms < 2000U) &&
        (idle_ms < 3000U || (has_partial && !pending))
    }
  },
} {
  let expired = (has_partial && partial_ms >= 2000U) ||
    ((pending || (!has_partial && !complete)) && idle_ms >= 3000U)
  poll_turn(expired, !pending && (complete || ended))
}
