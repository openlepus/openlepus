///|
/// Only Select and Renew authorize a write. Replay answers from the
/// existing deadline. Silence also suppresses the fallback NAK.
pub(all) enum Decision[L] {
  Select(Proposal)
  Renew(L)
  Replay
  Silence
  Unknown
}

///|
/// The store has advanced and selected the address in the active pool.
/// Supply exact client membership, the deadline of an assigned lease,
/// the receipt check and eligibility for extension at this address.
pub fn[L] request(
  row : Occupancy[L],
  belongs~ : Bool,
  selecting~ : Bool,
  xid~ : UInt32,
  now~ : UInt64,
  deadline~ : UInt64,
  retry~ : Bool,
  eligible~ : Bool,
) -> Decision[L] where {
  proof_ensure: action => authorized(row, belongs, selecting, xid, action),
  proof_ensure: action => {
    decided(
      row, belongs, selecting, xid, now, deadline, retry, eligible, action,
    )
  },
} {
  if !belongs {
    Unknown
  } else {
    match row {
      Pending(p) => if selecting && p.xid == xid { Select(p) } else { Unknown }
      Assigned(l, _, offer) => {
        let selected = match offer {
          Some(p) => if selecting && p.xid == xid { offer } else { None }
          None => None
        }
        match selected {
          Some(p) => Select(p)
          None =>
            if deadline <= now {
              Silence
            } else if retry || (!selecting && !eligible) {
              Replay
            } else if selecting {
              Unknown
            } else {
              Renew(l)
            }
        }
      }
      _ => Unknown
    }
  }
}

///|
pub(all) enum Removal {
  Ignore
  Release
  Decline
}

///|
/// The server identifier and hardware reservation gate precede this step.
pub fn[L] remove(
  row : Occupancy[L],
  belongs~ : Bool,
  decline~ : Bool,
) -> Removal where {
  proof_ensure: action => removal(row, belongs, decline, action),
} {
  if !belongs {
    Ignore
  } else {
    match row {
      Pending(_) => if decline { Decline } else { Ignore }
      Assigned(_, _, _) => if decline { Decline } else { Release }
      _ => Ignore
    }
  }
}
