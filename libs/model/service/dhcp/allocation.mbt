///|
fn offer(address : UInt32, seconds : UInt32) -> Reply {
  { kind: Offer, yiaddr: address, lease_seconds: Some(seconds), }
}

///|
/// The offer itself expires no later than any fixed lease deadline.
fn Proposal::seconds(self : Proposal, now : UInt64) -> UInt32 {
  match self.term {
    Duration(seconds) => seconds
    Until(deadline) => (deadline - now).to_uint()
  }
}

///|
/// An address is exclusive as soon as the offer is made. A client can
/// hold just one offer, even if it retries with a different transaction.
fn Engine::discover(
  self : Engine,
  req : Request,
  key : Client,
  checks : Int32,
) -> Action {
  let store = self.store
  let seconds = self.pool.duration(req.lease_seconds)
  let proposal : Proposal = {
    client: key,
    xid: req.xid,
    expires_at: store.now + 60UL,
    term: Duration(seconds),
    hostname: req.hostname,
  }
  for i, row in store.slots() {
    // A repeated DISCOVER cannot collect an unchecked offer or reserve
    // a second address by changing the transaction ID.
    if row.state is Checking(p, _) && p.client == key {
      return Done(None)
    }
    if self.pool.contains(row.address) &&
      row.state.belongs_to(key) &&
      self.eligible(req.chaddr, row.address) {
      let deadline = row.state.lease_deadline()
      match @state.discover(row.state, store.now, deadline, req.xid) {
        Wait => return Done(None)
        RepeatOffer(p) =>
          return Done(
            self.pending(req, Some(offer(row.address, p.seconds(store.now)))),
          )
        RepeatLease =>
          return Done(
            self.pending(
              req,
              Some(offer(row.address, (deadline - store.now).to_uint())),
            ),
          )
        Refresh => ()
      }
      // RFC 2131 §4.3.1. A new transaction without option 51 keeps the
      // previous expiry. Recompute the remaining lifetime even on retries.
      let proposal = match row.state {
        Assigned(lease, _, _) if req.lease_seconds is None ||
          lease.expires_at >= store.now + seconds.to_uint64() =>
          {
            ..proposal,
            term: Until(lease.expires_at),
            expires_at: proposal.expires_at.min(lease.expires_at),
          }
        _ => proposal
      }
      guard @state.offer(row.state, proposal) is Some(state) else { continue }
      store.set(i, state)
      store.record(Offered(row.address))
      return Done(
        self.pending(req, Some(offer(row.address, proposal.seconds(store.now)))),
      )
    }
  }
  self.candidate(req, proposal, checks)
}

///|
fn Engine::candidate(
  self : Engine,
  req : Request,
  proposal : Proposal,
  checks : Int32,
) -> Action {
  let store = self.store
  let state : Occupancy[Lease] = @state.candidate(
    proposal,
    checks,
    store.now,
    store.revision + 1UL,
  )
  guard self.next_free(req) is Some(address) && store.insert(address, state) else {
    store.record(Exhausted)
    return Done(None)
  }
  if checks > 0 {
    store.record(Checking(address))
    return Check({
      engine: self,
      request: req,
      address,
      token: store.revision,
      candidate: state,
      remaining: checks - 1,
    })
  }
  store.record(Offered(address))
  Done(self.pending(req, Some(offer(address, proposal.seconds(store.now)))))
}

///|
/// Selection of another server releases only this transaction's hold.
/// An existing lease is still valid until release, decline or expiry.
fn Store::withdraw(self : Store, key : Client, xid : UInt32) -> Unit {
  self.retain((i, row) => {
    let matches = match row.state {
      Checking(p, _) | Pending(p) | Assigned(_, _, Some(p)) => p.client == key
      _ => false
    }
    self.apply_sweep(i, @state.withdraw(row.state, matches, xid), silent=false)
  })
}

///|
fn Store::reject(self : Store, address : UInt32) -> Reply {
  self.record(Rejected(address))
  { kind: Nak, yiaddr: 0U, lease_seconds: None, }
}

///|
/// RFC 2131 §4.3.2. SELECTING must match the offer. INIT-REBOOT on the
/// right link with no known binding is silent. Renewal and rebinding
/// have the same server-side test on a directly attached link.
fn Engine::request(self : Engine, req : Request, key : Client) -> Reply? {
  let store = self.store
  let address = req.requested.unwrap_or(req.ciaddr)
  let phase : Phase = match req.server_id {
    Some(server) if server != self.pool.network.server_id => {
      store.withdraw(key, req.xid)
      return None
    }
    Some(_) => Selecting
    None if req.requested is Some(_) => Reboot
    None => Extend
  }
  if !self.pool.on_link(address) {
    return Some(store.reject(address))
  }
  if self.pool.contains(address) && store.find(address) is Some(i) {
    let state = store.rows[i].state
    let belongs = state.belongs_to(key)
    let selecting = phase == Selecting
    let deadline = state.lease_deadline()
    // Receipt timestamps are taken at the grant. A client may reuse
    // the same renewal xid at T1.
    let retry = belongs &&
      deadline > store.now &&
      state is Assigned(_, Some(r), _) &&
      @rules.replay(
        selecting,
        r.phase == phase,
        r.xid == req.xid,
        store.now - r.at,
        deadline - r.at,
      )
    let eligible = belongs &&
      !selecting &&
      !retry &&
      self.eligible(req.chaddr, address)
    match
      @state.request(
        state,
        belongs~,
        selecting~,
        xid=req.xid,
        now=store.now,
        deadline~,
        retry~,
        eligible~,
      ) {
      Select(p) => {
        let hostname = match (p.hostname, state) {
          (None, Assigned(lease, _, _)) => lease.hostname
          _ => p.hostname
        }
        return Some(store.grant(i, req, phase, p.seconds(store.now), hostname))
      }
      Renew(lease) => {
        let seconds = self.pool.duration(req.lease_seconds)
        return Some(store.grant(i, req, phase, seconds, lease.hostname))
      }
      // Honor a lost ACK or a trial binding that conflicts with a
      // restored reservation without extending the promise.
      Replay =>
        return Some({
          kind: Ack,
          yiaddr: address,
          lease_seconds: Some((deadline - store.now).to_uint()),
        })
      Silence => return None
      Unknown => ()
    }
  }
  if phase == Selecting ||
    store
    .slots()
    .any(row => row.state is Assigned(_, _, _) && row.state.belongs_to(key)) {
    Some(store.reject(address))
  } else {
    None
  }
}

///|
fn Store::grant(
  self : Store,
  i : Int32,
  req : Request,
  phase : Phase,
  seconds : UInt32,
  hostname : Bytes?,
) -> Reply {
  let row = self.rows[i]
  let address = row.address
  let renew = row.state is Assigned(_, _, _)
  // A short renewal can arrive out of order, or its ACK can be lost.
  // Honor the deadline already promised to the holder in either case.
  let seconds = match row.state {
    Assigned(lease, _, _) =>
      @rules.renewal(seconds, (lease.expires_at - self.now).to_uint())
    _ => seconds
  }
  if !renew {
    // A client can miss the ACK for a new address after a pool change.
    // Keep the old promise through its deadline even if the pool returns.
    // Only the new binding can be renewed or reported as a client.
    let key = req.client()
    for j, other in self.slots() {
      if other.address != address &&
        other.state is Assigned(previous, _, _) &&
        @state.transfer(
          other.state,
          previous.client() == key,
          previous.expires_at,
        )
        is Some(hold) {
        self.set(j, hold)
        self.record(Held(other.address))
      }
    }
  }
  let lease : Lease = {
    address,
    chaddr: req.chaddr,
    client_id: req.client_id,
    hostname: if req.hostname is Some(_) {
      req.hostname
    } else {
      hostname
    },
    expires_at: self.now + seconds.to_uint64(),
  }
  let receipt : Receipt = { xid: req.xid, phase, at: self.now, }
  self.set(i, @state.bind(lease, receipt))
  self.record(if renew { Renewed(address) } else { Bound(address) })
  { kind: Ack, yiaddr: address, lease_seconds: Some(seconds), }
}
