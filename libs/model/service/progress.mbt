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
