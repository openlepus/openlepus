///|
/// Multicast replies for a unique record have a one second minimum
/// interval. A competing probe needs a response within its shorter window.
pub fn multicast_due(
  elapsed_ms : UInt64,
  probe : Bool,
) -> Bool where {
  proof_ensure: due => {
    due == (elapsed_ms >= 1000UL || (probe && elapsed_ms >= 250UL))
  },
} {
  if probe {
    elapsed_ms >= 250UL
  } else {
    elapsed_ms >= 1000UL
  }
}
