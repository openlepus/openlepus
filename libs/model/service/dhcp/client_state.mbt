///|
/// One accepted lease, before or after the device adapter applies its plan.
#derive(Eq, Debug)
pub(all) struct ClientGrant {
  reply : ClientReply
  address : UInt32
  deadlines : ClientDeadlines
}

///|
/// The caller sends packets, validates and applies the complete configuration,
/// and withdraws it when requested. A Send with no server is broadcast.
#derive(Eq, Debug)
pub(all) enum ClientAction {
  ClientIdle
  ClientSend(UInt32, ClientWirePhase, UInt32?)
  ClientApply(ClientGrant)
  ClientWithdraw
}

///|
enum ClientState {
  Discovering(UInt32)
  Selecting(UInt32, UInt32, UInt32, UInt64?)
  BoundClient(ClientGrant)
  RenewingClient(ClientGrant, UInt32, UInt64?)
  RebindingClient(ClientGrant, UInt32, UInt64?)
  ApplyingClient(ClientGrant, ClientGrant?)
  StoppedClient
}

///|
/// The adapter supplies monotonic milliseconds, candidate transaction IDs
/// and successful send times. The machine decides when to retransmit.
pub struct ClientMachine {
  mac : Bytes
  mut state : ClientState
  mut last_at : UInt64
  mut started : UInt64
  mut last_send : UInt64
  mut retry_delay : UInt64
}

///|
pub fn ClientMachine::start(
  mac : Bytes,
  xid : UInt32,
  now : UInt64,
) -> ClientMachine? {
  guard valid_client(mac, None, None) else { return None }
  Some({
    mac,
    state: Discovering(xid),
    last_at: now,
    started: now,
    last_send: now,
    retry_delay: 0UL,
  })
}

///|
/// Retransmissions preserve the transaction and the first successful send time.
pub fn ClientMachine::outbound(self : ClientMachine) -> ClientAction {
  match self.state {
    Discovering(xid) => ClientSend(xid, ClientDiscover, None)
    Selecting(xid, address, server, _) =>
      ClientSend(xid, ClientSelecting(address, server), None)
    RenewingClient(grant, xid, _) =>
      ClientSend(xid, ClientRenew(grant.address), Some(grant.reply.server_id))
    RebindingClient(grant, xid, _) =>
      ClientSend(xid, ClientRebind(grant.address), None)
    _ => ClientIdle
  }
}

///|
/// Call only after the packet was actually sent; ACKs received before this
/// confirmation cannot create a lease. Repeated sends never extend its basis.
pub fn ClientMachine::sent(self : ClientMachine, now : UInt64) -> Bool {
  guard now >= self.last_at else { return false }
  self.last_at = now
  self.state = match self.state {
    Selecting(xid, address, server, sent) =>
      Selecting(xid, address, server, Some(sent.unwrap_or(now)))
    RenewingClient(grant, xid, sent) =>
      RenewingClient(grant, xid, Some(sent.unwrap_or(now)))
    RebindingClient(grant, xid, sent) =>
      RebindingClient(grant, xid, Some(sent.unwrap_or(now)))
    Discovering(_) => self.state
    _ => return false
  }
  self.last_send = now
  self.retry_delay = match self.state {
    Discovering(_) | Selecting(_, _, _, _) =>
      if self.retry_delay == 0UL {
        2000UL
      } else {
        (self.retry_delay * 2UL).min(60000UL)
      }
    _ => 60000UL
  }
  true
}

///|
/// The adapter retains the same deadline after losing a transport.
pub fn ClientDeadlines::expired(self : ClientDeadlines, now : UInt64) -> Bool {
  @rules.lease_expired(self.expires_at, now)
}

///|
/// Supply a fresh candidate for rediscovery or renewal. Lease deadlines
/// take precedence over retransmissions, including at exact equality.
pub fn ClientMachine::tick(
  self : ClientMachine,
  now : UInt64,
  xid : UInt32,
) -> ClientAction {
  guard now >= self.last_at else { return ClientIdle }
  self.last_at = now
  match self.state {
    Discovering(current) | Selecting(current, _, _, _) if @rules.acquisition_expired(
        self.started,
        now,
      ) => {
      let next = if xid == current { current ^ 1U } else { xid }
      self.state = Discovering(next)
      self.started = now
      self.retry_delay = 0UL
      return self.outbound()
    }
    _ => ()
  }
  let active = match self.state {
    BoundClient(grant)
    | RenewingClient(grant, _, _)
    | RebindingClient(grant, _, _) => Some(grant)
    ApplyingClient(grant, previous) =>
      if grant.deadlines.expired(now) {
        Some(grant)
      } else {
        previous
      }
    _ => None
  }
  if active is Some(grant) && grant.deadlines.expired(now) {
    self.state = StoppedClient
    return ClientWithdraw
  }
  match self.state {
    BoundClient(grant) if grant.deadlines.rebind_at is Some(at) && now >= at => {
      self.state = RebindingClient(grant, xid, None)
      self.outbound()
    }
    BoundClient(grant) if grant.deadlines.renew_at is Some(at) && now >= at => {
      self.state = RenewingClient(grant, xid, None)
      self.outbound()
    }
    RenewingClient(grant, current, _) if grant.deadlines.rebind_at is Some(at) &&
      now >= at => {
      // Rebinding is a new broadcast request phase, even though it retains
      // the transaction ID. An ACK from another server is admissible only
      // after that request was sent, and its lease is anchored to that send.
      self.state = RebindingClient(grant, current, None)
      self.outbound()
    }
    _ if self.retry_delay > 0UL && now - self.last_send >= self.retry_delay =>
      self.outbound()
    _ => ClientIdle
  }
}

///|
/// Parse and validate transaction identity separately from device settings.
/// An ACK proposes a plan; the caller must accept it after applying the plan.
pub fn ClientMachine::receive(
  self : ClientMachine,
  reply : ClientReply,
  now : UInt64,
) -> ClientAction {
  guard now >= self.last_at else { return ClientIdle }
  self.last_at = now
  match self.state {
    Discovering(_) | Selecting(_, _, _, _) if @rules.acquisition_expired(
        self.started,
        now,
      ) => ClientIdle
    Discovering(xid) => {
      guard reply.kind == Offer &&
        reply.address != 0U &&
        client_reply_matches(reply, xid, self.mac, None) else {
        return ClientIdle
      }
      self.state = Selecting(xid, reply.address, reply.server_id, None)
      self.outbound()
    }
    Selecting(xid, address, server, Some(sent)) =>
      self.receive_grant(reply, now, xid, address, Some(server), sent, None)
    RenewingClient(grant, xid, Some(sent)) =>
      self.receive_grant(
        reply,
        now,
        xid,
        grant.address,
        Some(grant.reply.server_id),
        sent,
        Some(grant),
      )
    RebindingClient(grant, xid, Some(sent)) =>
      self.receive_grant(
        reply,
        now,
        xid,
        grant.address,
        None,
        sent,
        Some(grant),
      )
    _ => ClientIdle
  }
}

///|
fn ClientMachine::receive_grant(
  self : ClientMachine,
  reply : ClientReply,
  now : UInt64,
  xid : UInt32,
  address : UInt32,
  server : UInt32?,
  sent : UInt64,
  previous : ClientGrant?,
) -> ClientAction {
  if previous is Some(grant) && grant.deadlines.expired(now) {
    self.state = StoppedClient
    return ClientWithdraw
  }
  guard client_reply_matches(reply, xid, self.mac, server) else {
    return ClientIdle
  }
  if reply.kind == Nak {
    self.state = StoppedClient
    return ClientWithdraw
  }
  guard reply.kind == Ack &&
    (reply.address == address || (previous is Some(_) && reply.address == 0U)) &&
    reply.lease_seconds is Some(seconds) &&
    client_deadlines(
      seconds,
      reply.renewal_seconds,
      reply.rebinding_seconds,
      sent,
      now,
    )
    is Some(deadlines) else {
    return ClientIdle
  }
  let grant = { reply, address, deadlines, }
  self.state = ApplyingClient(grant, previous)
  ClientApply(grant)
}

///|
/// The adapter confirms only after validating and applying the whole plan.
/// A failed application stops this generation and requires WAN cleanup.
pub fn ClientMachine::applied(
  self : ClientMachine,
  success : Bool,
  now : UInt64,
) -> ClientAction {
  guard now >= self.last_at else { return ClientIdle }
  self.last_at = now
  guard self.state is ApplyingClient(grant, previous) else { return ClientIdle }
  if !success ||
    grant.deadlines.expired(now) ||
    (previous is Some(old) && old.deadlines.expired(now)) {
    self.state = StoppedClient
    return ClientWithdraw
  }
  self.state = BoundClient(grant)
  ClientIdle
}
