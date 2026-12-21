///|
/// The common unchanged case has no payload. Replacement rows are
/// allocated only on a real edit. L is the store's immutable Lease.
pub(all) enum Sweep[L] {
  Keep
  Withdraw
  Available
  Expire
  Promote(Occupancy[L])
  Detach(Occupancy[L])
}

///|
/// Stop or replace a generation. The old lease survives unchanged,
/// but even a live offer and the last ACK receipt must be forgotten.
pub fn[L] retire(
  row : Occupancy[L],
) -> Sweep[L] where {
  proof_ensure: step => retired(row, step),
  proof_ensure: step => subset(row, step),
} {
  match row {
    Checking(_, _) | Pending(_) => Withdraw
    Assigned(l, _, _) => Detach(Assigned(l, None, None))
    Held(_) | Quarantined(_) => Keep
  }
}

///|
/// The store supplies occupancy of the durable promise at now, including
/// its optional guard second. Checks and offers never use the guard.
pub fn[L] advance(
  row : Occupancy[L],
  now : UInt64,
  occupied : Bool,
) -> Sweep[L] where {
  proof_ensure: step => timed(row, now, occupied, step),
  proof_ensure: step => subset(row, step),
} {
  match row {
    Checking(p, _) => if p.expires_at <= now { Withdraw } else { Keep }
    Pending(p) => if p.expires_at <= now { Withdraw } else { Keep }
    Quarantined(_) | Held(_) => if occupied { Keep } else { Available }
    Assigned(l, r, extra) =>
      match extra {
        Some(p) =>
          if occupied {
            if p.expires_at <= now {
              Detach(Assigned(l, r, None))
            } else {
              Keep
            }
          } else if p.expires_at > now {
            Promote(Pending(p))
          } else {
            Expire
          }
        None => if occupied { Keep } else { Expire }
      }
  }
}

///|
/// A foreign selection or failed check only withdraws a matching
/// transaction. The caller compares the full client key.
pub fn[L] withdraw(
  row : Occupancy[L],
  matches : Bool,
  xid : UInt32,
) -> Sweep[L] where {
  proof_ensure: step => withdrawn(row, matches, xid, step),
  proof_ensure: step => subset(row, step),
} {
  if !matches {
    Keep
  } else {
    match row {
      Checking(p, _) => if p.xid == xid { Withdraw } else { Keep }
      Pending(p) => if p.xid == xid { Withdraw } else { Keep }
      Assigned(l, r, Some(p)) =>
        if p.xid == xid {
          Detach(Assigned(l, r, None))
        } else {
          Keep
        }
      _ => Keep
    }
  }
}
