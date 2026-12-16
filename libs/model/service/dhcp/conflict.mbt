///|
/// One server-side check on a directly attached link. Silence is usable
/// only after a successful send and observation for the whole interval.
pub const CHECK_MS = 100

///|
pub(all) enum Evidence {
  Occupied
  Silent
  Inconclusive
}

///|
/// Complete one check at a time. Persist the final snapshot even when
/// Done has no reply, since a conflict can exhaust the available pool.
pub(all) enum Action {
  Check(AddressCheck)
  Done(PendingReply?)
}

///|
/// The engine fences replacement. A per-slot token also fences reuse
/// of the same candidate and xid while another client makes progress.
struct AddressCheck {
  engine : Engine
  request : Request
  address : UInt32
  token : UInt64
  remaining : Int32
}

///|
/// Resolve up to four fresh candidates per DISCOVER. A current offer
/// or binding, including a restored one, needs no new observation.
pub fn Engine::begin(self : Engine, now : UInt64, request : Request) -> Action {
  self.step(now, request, 4)
}

///|
fn Store::quarantine(self : Store, row : Slot) -> Unit {
  row.state = Quarantined(self.now + 600UL)
  self.record(Conflict(row.address))
}

///|
fn AddressCheck::active(self : AddressCheck) -> Slot? {
  guard self.engine.current() &&
    self.engine.store.find(self.address) is Some(row) &&
    row.state is Checking(_, token) &&
    self.token == token else {
    return None
  }
  Some(row)
}

///|
/// A different DHCP packet can withdraw a check while its reply is in
/// flight. Discard retired checks before reusing adapter capacity.
pub fn AddressCheck::current(self : AddressCheck) -> Bool {
  self.active() is Some(_)
}

///|
/// Consume this candidate once. Only an observed conflict permits another
/// check. A failed transport or an overdue observation cannot grant a lease.
pub fn AddressCheck::finish(
  self : AddressCheck,
  now : UInt64,
  evidence : Evidence,
) -> Action {
  let engine = self.engine
  let store = engine.store
  guard store.accepts_time(now) &&
    self.active() is Some(row) &&
    row.state is Checking(proposal, _) else {
    return Done(None)
  }
  store.advance(now)
  guard now < proposal.expires_at else { return Done(None) }
  match evidence {
    Occupied => {
      store.quarantine(row)
      if self.remaining > 0 {
        engine.candidate(self.request, proposal, self.remaining)
      } else {
        Done(None)
      }
    }
    Inconclusive => {
      store.withdraw(proposal.client, proposal.xid)
      Done(None)
    }
    Silent => {
      row.state = Pending({ ..proposal, expires_at: now + 60UL, })
      store.record(Offered(row.address))
      let reply = offer(row.address, proposal.seconds(now))
      Done(engine.pending(self.request, Some(reply)))
    }
  }
}

///|
/// Ethernet II ARP request from the server's configured address. This is
/// a DHCP server check, separate from a client's RFC 5227 address probes.
pub fn AddressCheck::arp_request(self : AddressCheck, device : Bytes) -> Bytes? {
  guard self.current() && valid_client(device, None, None) else { return None }
  let data = @buffer.Buffer(capacity=42)
  data.write_bytesview(b"\xff\xff\xff\xff\xff\xff")
  data.write_bytesview(device)
  data.write_bytesview(b"\x08\x06\x00\x01\x08\x00\x06\x04\x00\x01")
  data.write_bytesview(device)
  data.write_uint_be(self.engine.pool.network.server_id)
  data.write_bytesview(b"\x00\x00\x00\x00\x00\x00")
  data.write_uint_be(self.address)
  Some(data.to_bytes())
}

///|
/// A reply must identify the checked address, target this server and
/// have matching Ethernet and ARP senders. Ignore unrelated traffic.
pub fn AddressCheck::matches(
  self : AddressCheck,
  device : Bytes,
  frame : BytesView,
) -> Bool {
  frame.length() >= 42 &&
  (
    frame[:6].equal_to_bytes(device) ||
    frame[:6].equal_to_bytes(b"\xff\xff\xff\xff\xff\xff")
  ) &&
  frame[12:22].equal_to_bytes(b"\x08\x06\x00\x01\x08\x00\x06\x04\x00\x02") &&
  frame[6:12] == frame[22:28] &&
  !frame[6:12].equal_to_bytes(device) &&
  (frame[6] & 1) == 0 &&
  !frame[6:12].equal_to_bytes(b"\x00\x00\x00\x00\x00\x00") &&
  word(frame[28], frame[29], frame[30], frame[31]) == self.address &&
  frame[32:38].equal_to_bytes(device) &&
  word(frame[38], frame[39], frame[40], frame[41]) ==
  self.engine.pool.network.server_id &&
  self.current()
}
