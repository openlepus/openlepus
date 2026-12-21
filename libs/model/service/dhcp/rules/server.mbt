///|
/// Only the active generation owns its scope. A new generation is
/// allocated only when the previous one is below UInt64::MAX.
pub fn writer(
  running : Bool,
  current : UInt64,
  handle : UInt64,
) -> Bool where {
  proof_ensure: allowed => allowed == (running && current == handle),
  proof_ensure: allowed => !allowed || handle >= current,
} {
  running && handle == current
}

///|
/// A truncated adapter clock may retain the address for the last second.
/// This guards allocation only. It never extends an advertised lifetime.
pub fn occupied(
  deadline : UInt64,
  now : UInt64,
  guard_second : Bool,
) -> Bool where {
  proof_ensure: held => {
    if guard_second {
      held == (now <= deadline)
    } else {
      held == (now < deadline)
    }
  },
} {
  deadline > now || (guard_second && deadline == now)
}

///|
/// Preserve the original promise even if a short renewal arrives late.
pub fn renewal(
  request : UInt32,
  remaining : UInt32,
) -> UInt32 where {
  proof_ensure: duration => duration >= remaining,
  proof_ensure: duration => duration >= request,
  proof_ensure: duration => duration == remaining || duration == request,
} {
  if remaining > request {
    remaining
  } else {
    request
  }
}

///|
/// SELECTING recovers a lost ACK. Other phases allow xid reuse from T1.
pub fn replay(
  selecting : Bool,
  same_phase : Bool,
  same_xid : Bool,
  elapsed : UInt64,
  duration : UInt64,
) -> Bool where {
  proof_ensure: retry => {
    retry == (same_phase && same_xid && (selecting || elapsed < duration / 2UL))
  },
} {
  same_phase && same_xid && (selecting || elapsed < duration / 2UL)
}

///|
/// A response is tied to the revision and clock sample of its decision.
/// Check for a reversed delivery clock again after each asynchronous wait.
pub fn publishable(
  current : Bool,
  revision : UInt64,
  expected : UInt64,
  clock : UInt64,
  received : UInt64,
  checked : UInt64,
  now : UInt64,
) -> Bool where {
  proof_ensure: ok => {
    !ok || (current && expected == revision && received == clock)
  },
  proof_ensure: ok => {
    !ok || (received <= now && checked <= now && now <= 0xffffffff00000000UL)
  },
  proof_ensure: ok => {
    ok ||
    !current ||
    expected != revision ||
    received != clock ||
    now < clock ||
    now < checked ||
    now > 0xffffffff00000000UL
  },
} {
  current &&
  revision == expected &&
  clock == received &&
  valid_time(clock, now) &&
  now >= checked
}

///|
pub fn valid_time(
  clock : UInt64,
  now : UInt64,
) -> Bool where {
  proof_ensure: valid => valid == (clock <= now && now <= 0xffffffff00000000UL),
} {
  now >= clock && now <= 0xffffffff00000000UL
}

///|
/// Check token equality only after finding the checking slot at the
/// original address. Unrelated store revisions do not cancel the probe.
pub fn active_probe(
  current : Bool,
  expected : UInt64,
  observed : UInt64,
) -> Bool where {
  proof_ensure: active => active == (current && expected == observed),
} {
  current && expected == observed
}
