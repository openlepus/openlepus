///|
/// Finite leases end at the first millisecond outside the grant.
pub fn lease_expired(
  deadline : UInt64?,
  now : UInt64,
) -> Bool where {
  proof_ensure: expired => {
    match deadline {
      None => !expired
      Some(limit) => if expired { now >= limit } else { now < limit }
    }
  },
} {
  match deadline {
    None => false
    Some(limit) => now >= limit
  }
}

///|
/// Millisecond offsets start at the request, even for a delayed ACK.
pub fn finite_grant(
  sent : UInt64,
  now : UInt64,
  renew : UInt64,
  rebind : UInt64,
  lease : UInt64,
) -> Bool where {
  proof_ensure: accepted => {
    accepted ==
    (
      sent <= now &&
      now - sent < lease &&
      0UL < renew &&
      renew < rebind &&
      rebind < lease &&
      lease <= 0xffffffffffffffffUL - sent
    )
  },
  proof_ensure: accepted => {
    !accepted ||
    (
      sent < sent + renew &&
      sent + renew < sent + rebind &&
      sent + rebind < sent + lease &&
      now < sent + lease
    )
  },
} {
  sent <= now &&
  renew > 0UL &&
  renew < rebind &&
  rebind < lease &&
  sent <= 0xffffffffffffffffUL - lease &&
  now < sent + lease
}
