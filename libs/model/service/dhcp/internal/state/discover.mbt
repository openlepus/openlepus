///|
pub(all) enum Discovery {
  Wait
  RepeatOffer(Proposal)
  RepeatLease
  Refresh
}

///|
/// The engine has found this client's eligible address. The guard
/// second blocks a new DISCOVER even if an earlier offer is still live.
pub fn[L] discover(
  row : Occupancy[L],
  now : UInt64,
  deadline : UInt64,
  xid : UInt32,
) -> Discovery where {
  proof_ensure: decision => discovery(row, now, deadline, xid, decision),
} {
  match row {
    Checking(_, _) | Held(_) | Quarantined(_) => Wait
    Pending(p) => if p.xid == xid { RepeatOffer(p) } else { Refresh }
    Assigned(_, receipt, extra) =>
      if deadline <= now {
        Wait
      } else {
        let replay = match receipt {
          Some(r) =>
            match r.phase {
              Selecting => r.xid == xid
              _ => false
            }
          None => false
        }
        let fallback = if replay { RepeatLease } else { Refresh }
        match extra {
          Some(p) => if p.xid == xid { RepeatOffer(p) } else { fallback }
          None => fallback
        }
      }
  }
}
