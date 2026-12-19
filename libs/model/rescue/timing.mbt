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
      _ => age_ms < (if upload { 120000U } else { 8000U })
    }
  },
} {
  let limit = if upload { 120000U } else { 8000U }
  if age_ms >= limit {
    Expired
  } else if ready || idle_ms >= 3500U {
    Ready
  } else {
    Wait
  }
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
      _ => elapsed_ms < 15000U
    }
  },
} {
  let heartbeat = 5000U
  if elapsed_ms >= 3U * heartbeat {
    Expired
  } else if pending || elapsed_ms >= heartbeat {
    Ready
  } else {
    Wait
  }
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
      Ready =>
        !pending && (complete || ended) && (!has_partial || partial_ms < 2000U)
      Wait => !has_partial || partial_ms < 2000U
      Expired => true
    }
  },
} {
  if (has_partial && partial_ms >= 2000U) ||
    ((pending || (!has_partial && !complete)) && idle_ms >= 3000U) {
    Expired
  } else if !pending && (complete || ended) {
    Ready
  } else {
    Wait
  }
}
