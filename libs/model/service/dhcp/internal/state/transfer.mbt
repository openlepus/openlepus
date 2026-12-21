///|
/// A new grant scans other addresses first. A matching binding becomes
/// a hold. The caller supplies client equality and the previous deadline.
pub fn[L] transfer(
  row : Occupancy[L],
  matches : Bool,
  deadline : UInt64,
) -> Occupancy[L]? where {
  proof_ensure: replacement => moved(row, matches, deadline, replacement),
  proof_ensure: replacement => {
    match replacement {
      Some(next) => carries(row, next) && clean(next)
      None => true
    }
  },
} {
  match row {
    Assigned(_, _, _) => if matches { Some(Held(deadline)) } else { None }
    _ => None
  }
}

///|
/// Both a new binding and a renewal replace the receipt and consume
/// the offer. Only a new binding needs the preceding transfer pass.
pub fn[L] bind(
  lease : L,
  receipt : Receipt,
) -> Occupancy[L] where {
  proof_ensure: row => same(row, Assigned(lease, Some(receipt), None)),
  proof_ensure: row => clean(row),
} {
  Assigned(lease, Some(receipt), None)
}
