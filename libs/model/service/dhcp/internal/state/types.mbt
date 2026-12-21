///|
#derive(Eq, Hash)
pub(all) enum Client {
  Identifier(Bytes)
  Hardware(Bytes)
}

///|
pub(all) enum OfferTerm {
  Duration(UInt32)
  Until(UInt64)
}

///|
pub(all) struct Proposal {
  client : Client
  xid : UInt32
  expires_at : UInt64
  term : OfferTerm
  hostname : Bytes?
}

///|
#derive(Eq)
pub(all) enum Phase {
  Selecting
  Reboot
  Extend
}

///|
pub(all) struct Receipt {
  xid : UInt32
  phase : Phase
  at : UInt64
}

///|
/// A repeated DISCOVER by a bound client must never shorten its lease.
/// Hold at most one offer and one ACK receipt at an address.
pub(all) enum Occupancy[L] {
  Checking(Proposal, UInt64)
  Pending(Proposal)
  Assigned(L, Receipt?, Proposal?)
  Quarantined(UInt64)
  Held(UInt64)
}
