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
      // The guard second reserves the address but is never a lease.
      if row.state is Assigned(lease, _, _) && lease.expires_at <= store.now {
        return Done(None)
      }
      if row.state.proposal() is Some(p) && p.xid == req.xid {
        return Done(
          self.pending(req, Some(offer(row.address, p.seconds(store.now)))),
        )
      }
      // A delayed copy of the original DISCOVER can arrive after the
      // ACK. Replaying the pair must not create a second transaction.
      if row.state is Assigned(lease, Some(r), _) &&
        r.phase == Selecting &&
        r.xid == req.xid {
        return Done(
          self.pending(
            req,
            Some(offer(row.address, (lease.expires_at - store.now).to_uint())),
          ),
        )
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
      let state : Occupancy = match row.state {
        Assigned(lease, receipt, _) => Assigned(lease, receipt, Some(proposal))
        Pending(_) => Pending(proposal)
        Checking(_, _) | Quarantined(_) | Held(_) => continue
      }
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
  let state : Occupancy = if checks > 0 {
    Checking({ ..proposal, expires_at: store.now + 2UL, }, store.revision + 1UL)
  } else {
    Pending(proposal)
  }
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
    if row.state is Checking(p, _) && p.client == key && p.xid == xid {
      self.record(Withdrawn(row.address))
      return false
    }
    guard row.state.proposal() is Some(p) && p.client == key && p.xid == xid else {
      return true
    }
    self.record(Withdrawn(row.address))
    match row.state {
      Pending(_) | Checking(_, _) => false
      Assigned(lease, receipt, _) => {
        self.set(i, Assigned(lease, receipt, None))
        true
      }
      Quarantined(_) | Held(_) => true
    }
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
  if self.pool.contains(address) &&
    store.find(address) is Some(i) &&
    store.rows[i].state.belongs_to(key) {
    let row = store.rows[i]
    if phase == Selecting && row.state.proposal() is Some(p) && p.xid == req.xid {
      let hostname = match (p.hostname, row.state) {
        (None, Assigned(lease, _, _)) => lease.hostname
        _ => p.hostname
      }
      return Some(store.grant(i, req, phase, p.seconds(store.now), hostname))
    }
    if row.state is Assigned(lease, receipt, _) {
      guard lease.expires_at > store.now else { return None }
      // Retransmit a lost ACK without turning a retry into a new lease.
      // Clients can reuse a renewal xid at T1.
      let retry = receipt is Some(r) &&
        @rules.replay(
          phase == Selecting,
          r.phase == phase,
          r.xid == req.xid,
          store.now - r.at,
          lease.expires_at - r.at,
        )
      // A restored reservation can conflict with an unexpired trial
      // binding. Honor its original deadline without extending it.
      if retry || (phase != Selecting && !self.eligible(req.chaddr, address)) {
        return Some({
          kind: Ack,
          yiaddr: address,
          lease_seconds: Some((lease.expires_at - store.now).to_uint()),
        })
      }
      if phase != Selecting {
        let seconds = self.pool.duration(req.lease_seconds)
        return Some(store.grant(i, req, phase, seconds, lease.hostname))
      }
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
        previous.client() == key {
        self.set(j, Held(previous.expires_at))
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
  self.set(i, Assigned(lease, Some(receipt), None))
  self.record(if renew { Renewed(address) } else { Bound(address) })
  { kind: Ack, yiaddr: address, lease_seconds: Some(seconds), }
}
