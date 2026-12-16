///|
priv enum Validity {
  Untimed
  Proposed(Proposal)
  Committed(UInt64)
}

///|
/// One response awaiting publication. The adapter keeps it only until
/// delivery or cancellation. Never replay the allocating transition.
struct PendingReply {
  engine : Engine
  revision : UInt64
  received : UInt64
  reply : Reply
  validity : Validity
  mut checked : UInt64
}

///|
/// Process one request as in receive, but retain the original deadlines
/// across an asynchronous checkpoint. Commit the resulting state before
/// handing any packet to the transport.
pub fn Engine::prepare(
  self : Engine,
  now : UInt64,
  request : Request,
) -> PendingReply? {
  guard self.receive(now, request) is Some(reply) else { return None }
  let validity = match reply.kind {
    Offer => {
      guard self.store.find(reply.yiaddr) is Some(row) else { return None }
      if row.proposal() is Some(p) && p.xid == request.xid {
        Proposed(p)
      } else if row.state is Assigned(lease, _, _) {
        // A repeated DISCOVER after SELECTING replays the binding.
        Committed(lease.expires_at)
      } else {
        return None
      }
    }
    Ack if reply.lease_seconds is Some(ttl) => Committed(now + ttl.to_uint64())
    Ack | Nak => Untimed
  }
  Some({
    engine: self,
    revision: self.store.revision,
    received: now,
    checked: now,
    reply,
    validity,
  })
}

///|
/// Revalidate before sending. A new offer advertises a duration, while
/// an existing lease has an absolute deadline even on retransmission.
/// Discard the work on None, including a reversed sample between checks.
pub fn PendingReply::at(self : PendingReply, now : UInt64) -> Reply? {
  let store = self.engine.store
  guard self.engine.current() &&
    store.revision == self.revision &&
    store.now == self.received &&
    store.accepts_time(now) &&
    now >= self.checked else {
    return None
  }
  self.checked = now
  let ttl = match self.validity {
    Untimed => return Some(self.reply)
    Proposed(p) => {
      guard now < p.expires_at else { return None }
      p.seconds(now)
    }
    Committed(deadline) => {
      guard now < deadline else { return None }
      (deadline - now).to_uint()
    }
  }
  Some({ ..self.reply, lease_seconds: Some(ttl), })
}
