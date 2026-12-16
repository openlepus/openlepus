///|
#derive(Eq, Debug)
pub(all) struct Reply {
  kind : ReplyType
  yiaddr : UInt32
  lease_seconds : UInt32?
}

///|
/// The identifier is opaque. The hardware address is the identity only
/// when the request omits option 61. A hostname does not establish identity.
#derive(Eq, Debug)
pub(all) struct Lease {
  address : UInt32
  chaddr : Bytes
  client_id : Bytes?
  hostname : Bytes?
  expires_at : UInt64
}

///|
#derive(Eq, Debug)
pub(all) struct AddressHold {
  address : UInt32
  expires_at : UInt64
}

///|
#derive(Eq, Debug)
pub(all) struct Counts {
  total : Int32
  available : Int32
  offered : Int32
  bound : Int32
  declined : Int32
  held : Int32
}

///|
#derive(Eq, Debug)
pub(all) enum Event {
  Started
  Checking(UInt32)
  Offered(UInt32)
  Withdrawn(UInt32)
  Bound(UInt32)
  Renewed(UInt32)
  Released(UInt32)
  Held(UInt32)
  Expired(UInt32)
  Conflict(UInt32)
  Available(UInt32)
  Exhausted
  Rejected(UInt32)
}

///|
#derive(Eq, Debug)
pub(all) struct Change {
  revision : UInt64
  at : UInt64
  event : Event
}

///|
/// Changes are a bounded suffix for this generation. On a new generation
/// or a revision gap, replace the local view with the full lease list.
#derive(Eq, Debug)
pub(all) struct Snapshot {
  scope : Scope
  generation : UInt64
  revision : UInt64
  pool : Pool
  counts : Counts
  leases : Array[Lease]
  conflicts : Array[AddressHold]
  holds : Array[AddressHold]
  changes : Array[Change]
}

///|
#derive(Eq, Hash)
priv enum Client {
  Identifier(Bytes)
  Hardware(Bytes)
}

///|
fn client(chaddr : Bytes, client_id : Bytes?) -> Client {
  match client_id {
    Some(id) => Identifier(id)
    None => Hardware(chaddr)
  }
}

///|
fn Lease::client(self : Lease) -> Client {
  client(self.chaddr, self.client_id)
}

///|
fn Request::client(self : Request) -> Client {
  client(self.chaddr, self.client_id)
}

///|
/// Check inputs from adapters as well as the decoder. Never retain an
/// unbounded identifier or host name supplied through the typed API.
fn valid_client(chaddr : Bytes, id : Bytes?, hostname : Bytes?) -> Bool {
  chaddr.length() == 6 &&
  (chaddr[0] & b'\x01') == b'\x00' &&
  chaddr != b"\x00\x00\x00\x00\x00\x00" &&
  (id is None || (id is Some(bytes) && bytes.length() is (2..<=1472))) &&
  (hostname is None || (hostname is Some(name) && name.length() is (1..<=255)))
}

///|
priv enum OfferTerm {
  Duration(UInt32)
  Until(UInt64)
}

///|
priv struct Proposal {
  client : Client
  xid : UInt32
  expires_at : UInt64
  term : OfferTerm
  hostname : Bytes?
}

///|
#derive(Eq)
priv enum Phase {
  Selecting
  Reboot
  Extend
}

///|
priv struct Receipt {
  xid : UInt32
  phase : Phase
  at : UInt64
}

///|
/// A repeated DISCOVER by a bound client must never shorten its lease.
/// Hold at most one offer and one ACK receipt at an address.
priv enum Occupancy {
  Checking(Proposal, UInt64)
  Pending(Proposal)
  Assigned(Lease, Receipt?, Proposal?)
  Quarantined(UInt64)
  Held(UInt64)
}

///|
priv struct Slot {
  address : UInt32
  mut state : Occupancy
}

///|
fn Slot::proposal(self : Slot) -> Proposal? {
  match self.state {
    Checking(_, _) => None
    Pending(proposal) => Some(proposal)
    Assigned(_, _, proposal) => proposal
    Quarantined(_) | Held(_) => None
  }
}

///|
fn Slot::belongs_to(self : Slot, key : Client) -> Bool {
  match self.state {
    Checking(_, _) => false
    Pending(p) => p.client == key
    Assigned(lease, _, _) => lease.client() == key
    Quarantined(_) | Held(_) => false
  }
}
