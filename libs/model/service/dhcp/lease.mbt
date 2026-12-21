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
using @state {
  type Client,
  type Proposal,
  type Phase,
  type Occupancy,
  type Receipt,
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
fn Occupancy::proposal(self : Occupancy[Lease]) -> Proposal? {
  match self {
    Checking(_, _) => None
    Pending(proposal) => Some(proposal)
    Assigned(_, _, proposal) => proposal
    Quarantined(_) | Held(_) => None
  }
}

///|
fn Occupancy::belongs_to(self : Occupancy[Lease], key : Client) -> Bool {
  match self {
    Checking(_, _) => false
    Pending(p) => p.client == key
    Assigned(lease, _, _) => lease.client() == key
    Quarantined(_) | Held(_) => false
  }
}

///|
/// A non-binding has no lease time. Only Assigned can replay a grant.
fn Occupancy::lease_deadline(self : Occupancy[Lease]) -> UInt64 {
  match self {
    Assigned(lease, _, _) => lease.expires_at
    _ => 0UL
  }
}
