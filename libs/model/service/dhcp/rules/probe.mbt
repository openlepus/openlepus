///|
pub(all) enum Window {
  Observe
  CheckOwner
  Reject
}

///|
/// A drained queue permits an ownership check only after a full ARP window.
pub fn probe_window(
  now : UInt64,
  sent : UInt64,
  window : UInt64,
  drained~ : Bool,
) -> Window where {
  proof_ensure: result => {
    match result {
      Observe => now >= sent && now - sent < window
      CheckOwner => drained && now >= sent && now - sent >= window
      Reject => now < sent || (!drained && now - sent >= window)
    }
  },
} {
  if now < sent {
    Reject
  } else if now - sent < window {
    Observe
  } else if drained {
    CheckOwner
  } else {
    Reject
  }
}
