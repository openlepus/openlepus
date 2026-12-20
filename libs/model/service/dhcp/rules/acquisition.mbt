///|
/// Discovery and selection share one minute, even if the first offer is late.
pub fn acquisition_expired(
  started : UInt64,
  now : UInt64,
) -> Bool where {
  proof_ensure: expired => {
    if expired {
      now >= started && now - started >= 60000UL
    } else {
      now < started || now - started < 60000UL
    }
  },
} {
  now >= started && now - started >= 60000UL
}
