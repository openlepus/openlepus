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
