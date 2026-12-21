///|
fn retime(
  p : Proposal,
  until : UInt64,
) -> Proposal where {
  proof_ensure: next => retained(p, next, until),
} {
  {
    client: p.client,
    xid: p.xid,
    expires_at: until,
    term: p.term,
    hostname: p.hostname,
  }
}

///|
/// A store inserts this row only at an absent address. Tokens use the
/// upcoming change revision, which can wrap independently of generation.
pub fn[L] candidate(
  p : Proposal,
  checks : Int32,
  now : UInt64,
  token : UInt64,
) -> Occupancy[L] where {
  proof_ensure: row => fresh(row, p, checks, now, token),
  proof_ensure: row => carries(Held(0UL), row),
  proof_ensure: row => clean(row),
} {
  if checks > 0 {
    Checking(retime(p, now + 2UL), token)
  } else {
    Pending(p)
  }
}

///|
/// A new DISCOVER may replace the offer but not the binding or receipt.
pub fn[L] offer(
  row : Occupancy[L],
  p : Proposal,
) -> Occupancy[L]? where {
  proof_ensure: result => offered(row, p, result),
  proof_ensure: result => {
    match result {
      Some(next) => carries(row, next)
      None => true
    }
  },
} {
  match row {
    Assigned(l, r, _) => Some(Assigned(l, r, Some(p)))
    Pending(_) => Some(Pending(p))
    _ => None
  }
}

///|
/// Resolve after advance, using the row found again at the old address.
pub fn[L] complete(
  row : Occupancy[L],
  current : Bool,
  token : UInt64,
  now : UInt64,
) -> Proposal? where {
  proof_ensure: result => completed(row, current, token, now, result),
} {
  match row {
    Checking(p, t) =>
      if current && token == t && now < p.expires_at {
        Some(p)
      } else {
        None
      }
    _ => None
  }
}

///|
pub fn[L] cleared(
  p : Proposal,
  now : UInt64,
) -> Occupancy[L] where {
  proof_ensure: row => pending(row, p, now),
  proof_ensure: row => carries(Held(0UL), row),
  proof_ensure: row => clean(row),
  proof_ensure: row => !checking(row),
} {
  Pending(retime(p, now + 60UL))
}

///|
pub fn[L] quarantine(
  now : UInt64,
) -> Occupancy[L] where {
  proof_ensure: row => same(row, Quarantined(now + 600UL)),
  proof_ensure: row => carries(Held(0UL), row),
  proof_ensure: row => clean(row),
  proof_ensure: row => !checking(row),
} {
  Quarantined(now + 600UL)
}
