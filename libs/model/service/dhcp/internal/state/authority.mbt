///|
/// A generation never wraps. A failed activation must not consume the
/// last available number or retire a running instance.
pub fn successor(
  generation : UInt64,
) -> UInt64? where {
  proof_ensure: next => {
    match next {
      None => generation >= 0xffffffffffffffffUL
      Some(fresh) =>
        fresh > generation &&
        fresh == generation + 1UL &&
        fresh <= 0xffffffffffffffffUL
    }
  },
} {
  if generation < 0xffffffffffffffffUL {
    Some(generation + 1UL)
  } else {
    None
  }
}

///|
/// An additional reservation check is meaningful only when option 61
/// can survive a change of Ethernet address.
pub(all) enum Protection {
  CheckInterfaces
  CheckTarget
  Unrestricted
}

///|
/// Preserve the existing treatment of an in-flight check. An identifier
/// and xid alone can currently withdraw it on a foreign selection.
pub fn[L] protection(
  row : Occupancy[L],
  same_id : Bool,
  changed : Bool,
) -> Protection where {
  proof_ensure: policy => {
    match row {
      Assigned(_l, _r, _p) =>
        if same_id && changed {
          same(policy, CheckInterfaces)
        } else {
          same(policy, Unrestricted)
        }
      Pending(_) =>
        if same_id {
          same(policy, CheckTarget)
        } else {
          same(policy, Unrestricted)
        }
      _ => same(policy, Unrestricted)
    }
  },
} {
  match row {
    Assigned(_, _, _) =>
      if same_id && changed {
        CheckInterfaces
      } else {
        Unrestricted
      }
    Pending(_) => if same_id { CheckTarget } else { Unrestricted }
    Checking(_, _) | Held(_) | Quarantined(_) => Unrestricted
  }
}
