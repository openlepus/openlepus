///|
/// Debit ciphertext before passing a read to the TLS engine.
pub fn remaining_input(
  remaining : Int32,
  received : Int32,
) -> Int32? where {
  proof_ensure: result => {
    match result {
      Some(left) =>
        left >= 0 && left <= remaining && left + received == remaining
      None => received < 0 || received > remaining
    }
  },
} {
  if received >= 0 && received <= remaining {
    Some(remaining - received)
  } else {
    None
  }
}
