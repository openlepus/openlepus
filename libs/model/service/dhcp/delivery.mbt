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
  request : Request
  revision : UInt64
  epoch : Ref[Unit]
  received : UInt64
  reply : Reply
  validity : Validity
  mut checked : UInt64
}

///|
/// Like receive, without link checks. Retain the original deadlines
/// across an asynchronous checkpoint.
pub fn Engine::prepare(
  self : Engine,
  now : UInt64,
  request : Request,
) -> PendingReply? {
  guard self.step(now, request, 0) is Done(reply) else { return None }
  reply
}

///|
fn Engine::pending(
  self : Engine,
  request : Request,
  response : Reply?,
) -> PendingReply? {
  guard response is Some(reply) else { return None }
  let now = self.store.now
  let validity = match reply.kind {
    Offer => {
      guard self.store.find(reply.yiaddr) is Some(i) else { return None }
      let row = self.store.rows[i]
      if row.state.proposal() is Some(p) && p.xid == request.xid {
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
    request,
    revision: self.store.revision,
    epoch: self.store.epoch,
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
  guard physical_equal(self.epoch, store.epoch) else { return None }
  guard @rules.publishable(
    self.engine.current(),
    store.revision,
    self.revision,
    store.now,
    self.received,
    self.checked,
    now,
  ) else {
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
