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
) -> Poll {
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
pub fn event_poll(elapsed_ms : UInt32, pending~ : Bool) -> Poll {
  let heartbeat = 5000U
  if elapsed_ms >= 3U * heartbeat {
    Expired
  } else if pending || elapsed_ms >= heartbeat {
    Ready
  } else {
    Wait
  }
}
