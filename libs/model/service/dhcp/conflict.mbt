///|
/// One server-side check on a directly attached link. Silence is usable
/// only after a successful send and observation for the whole interval.
pub const CHECK_MS = 100

///|
/// Limit concurrent observations independently of the number of candidate
/// addresses one DISCOVER may try in sequence.
pub const MAX_CHECKS = 4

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
  candidate : Occupancy[Lease]
  remaining : Int32
}

///|
/// Start the observation window only after the adapter has sent the ARP
/// request. The adapter owns the socket or pump, never the lease decision.
pub struct Probe {
  check : AddressCheck
  priv device : Bytes
  priv sent_ms : UInt64
}

///|
pub fn AddressCheck::sent(
  self : AddressCheck,
  device : Bytes,
  now_ms : UInt64,
) -> Probe {
  { check: self, device, sent_ms: now_ms, }
}

///|
/// An ARP frame is borrowed for one step. The other events describe the
/// receive queue and carry monotonic milliseconds from the sender's clock.
pub(all) enum ProbeEvent {
  Arp(BytesView)
  Drained(UInt64)
  Busy(UInt64)
  Failed
}

///|
/// Return None while observation should continue. An empty queue before
/// the deadline cannot authorize an offer. The lease writer passes a final
/// result to check.finish, which fences late completions and replacements.
pub fn Probe::observe(self : Probe, event : ProbeEvent) -> Evidence? {
  match event {
    Arp(frame) =>
      if self.check.matches(self.device, frame) {
        Some(Occupied)
      } else {
        None
      }
    Failed => Some(Inconclusive)
    Drained(now) | Busy(now) =>
      match
        @rules.probe_window(
          now,
          self.sent_ms,
          CHECK_MS.to_uint64(),
          drained=event is Drained(_),
        ) {
        Observe => None
        CheckOwner if self.check.current() => Some(Silent)
        CheckOwner | Reject => Some(Inconclusive)
      }
  }
}

///|
/// Resolve up to four fresh candidates per DISCOVER. A current offer
/// or binding, including a restored one, needs no new observation.
pub fn Engine::begin(self : Engine, now : UInt64, request : Request) -> Action {
  self.step(now, request, 4)
}

///|
fn Store::quarantine(self : Store, i : Int32) -> Unit {
  self.set(i, @state.quarantine(self.now))
  self.record(Conflict(self.rows[i].address))
}

///|
fn AddressCheck::active(self : AddressCheck) -> Int32? {
  guard self.engine.store.find(self.address) is Some(i) &&
    self.engine.store.rows[i].state is Checking(_, token) &&
    physical_equal(self.candidate, self.engine.store.rows[i].state) &&
    @rules.active_probe(self.engine.current(), self.token, token) else {
    return None
  }
  Some(i)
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
  guard store.accepts_time(now) && self.current() else { return Done(None) }
  store.advance(now)
  // Expiring an earlier row can shift this check to a different index.
  guard store.find(self.address) is Some(i) &&
    @state.complete(store.rows[i].state, engine.current(), self.token, now)
    is Some(proposal) else {
    return Done(None)
  }
  match evidence {
    Occupied => {
      store.quarantine(i)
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
      store.set(i, @state.cleared(proposal, now))
      store.record(Offered(self.address))
      let reply = offer(self.address, proposal.seconds(now))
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
