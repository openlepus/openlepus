///|
/// PID 1 accepts one bounded root peer at a time. The listener is separate
/// from the network owner's endpoint and never accepts arbitrary PIDs.
priv struct SupervisorControl {
  listener : @profile.ControlListener
  requests : SupervisorRequests
  mut probe : (@profile.ControlPeer, @service.RestartRequest)?
  mut expires : Int64
  mut lease : @profile.ChangeLease?
  mut peer : @profile.ControlPeer?
  mut deadline : Int64
}

///|
fn SupervisorControl::open(generation : String) -> SupervisorControl? {
  guard SupervisorRequests::new(generation) is Some(requests) else {
    return None
  }
  guard @profile.ControlListener::open_for(SupervisorControl) is Some(listener) else {
    return None
  }
  Some({
    listener,
    requests,
    probe: None,
    expires: 0L,
    lease: None,
    peer: None,
    deadline: 0L,
  })
}

///|
fn SupervisorControl::release_lease(self : SupervisorControl) -> Unit {
  if self.lease is Some(lease) {
    lease.close()
    self.lease = None
    self.expires = 0L
  }
}

///|
fn SupervisorControl::release(self : SupervisorControl) -> Unit {
  if self.probe is Some((probe, _)) {
    probe.close()
    self.probe = None
  }
  if self.peer is Some(peer) {
    peer.close()
  }
  self.peer = None
  self.deadline = 0L
}

///|
fn SupervisorControl::close(self : SupervisorControl) -> Unit {
  self.release()
  ignore(self.requests.fail())
  self.release_lease()
  self.listener.close()
}

///|
fn SupervisorControl::fd(self : SupervisorControl) -> Int32 {
  if self.probe is Some((probe, _)) {
    return probe.fd()
  }
  match self.peer {
    Some(peer) => peer.fd()
    None => self.listener.fd()
  }
}

///|
fn SupervisorControl::timeout(self : SupervisorControl, now : Int64) -> Int32 {
  let deadline = if self.peer is Some(_) {
    if self.lease is Some(_) {
      self.deadline.min(self.expires)
    } else {
      self.deadline
    }
  } else if self.lease is Some(_) {
    self.expires
  } else {
    return -1
  }
  (deadline - now).max(0L).to_int()
}

///|
/// Both the local maintenance client and the manager must be root. PID 1
/// holds the change lease across the controller safety check and replacement.
/// Poll the controller socket separately so a slow owner cannot stall PID 1.
fn SupervisorControl::poll(
  self : SupervisorControl,
  manager : Child,
  network : Child,
  now : Int64,
  allowed~ : () -> Bool,
) -> (Child, Child) {
  self.requests.observe(manager, network)
  if self.lease is Some(_) && now >= self.expires {
    ignore(self.requests.fail())
    self.release_lease()
  }
  if self.probe is Some((probe, request)) && self.peer is Some(client) {
    let safe = if now >= self.deadline || self.lease is None || !allowed() {
      false
    } else {
      match probe.receive() {
        ControlIdle => return (manager, network)
        ControlPacket(b"settled") =>
          network is Running(pid, _, _) && probe.root_process_id() == Some(pid)
        _ => false
      }
    }
    let (answer, next_manager, next_network) = self.requests.admit(
      request,
      manager,
      network,
      safe~,
      now~,
    )
    if answer is Accepted {
      self.expires = now + 10000L
    } else {
      self.release_lease()
    }
    ignore(client.send(@utf8.encode(answer.wire())))
    self.release()
    return (next_manager, next_network)
  }
  if self.peer is Some(_) && now >= self.deadline {
    self.release()
  }
  if self.peer is None {
    let accepted = self.listener.accept() catch { _ => None }
    match accepted {
      Some(peer) => {
        self.peer = Some(peer)
        self.deadline = now + 2000L
      }
      None => return (manager, network)
    }
  }
  guard self.peer is Some(peer) else { return (manager, network) }
  let packet = match peer.receive() {
    ControlIdle => return (manager, network)
    ControlClosed | ControlInvalid => {
      self.release()
      return (manager, network)
    }
    ControlPacket(packet) => packet
  }
  if packet == b"snapshot" {
    let snapshot = self.requests.snapshot()
    let snapshot = if allowed() &&
      self.requests.pending is None &&
      snapshot.network is Some(_) &&
      snapshot.manager is Some(_) {
      snapshot
    } else {
      { ..snapshot, network: None, manager: None, }
    }
    let reply = snapshot.encode() catch { _ => "" }
    if !reply.is_empty() {
      ignore(peer.send(@utf8.encode(reply)))
    }
    self.release()
    return (manager, network)
  }
  if packet == b"ready" {
    let confirmed = match peer.root_process_id() {
      Some(pid) if self.requests.pending is None =>
        manager is Running(current, _, _) && current == pid
      Some(pid) => self.requests.complete_from_peer(manager, network, pid)
      None => false
    }
    if confirmed {
      self.release_lease()
    }
    ignore(peer.send(if confirmed { b"confirmed" } else { b"ignored" }))
    self.release()
    return (manager, network)
  }
  let (answer, next_manager, next_network) = try {
    let text = @utf8.decode(packet[:])
    let query = text.has_prefix("result ")
    let request = @service.SupervisorRestartIntent::decode(
      if query {
        text[7:].to_owned()
      } else {
        text
      },
    )
    let lease = if !query && self.lease is None {
      match @profile.ChangeLease::acquire() {
        Acquired(lease) => Some(lease)
        Busy | Unavailable => None
      }
    } else {
      None
    }
    let (answer, next_manager, next_network) = self.requests.admit(
      request.request(),
      manager,
      network,
      safe=request.target is Manager && lease is Some(_) && allowed(),
      now~,
    )
    if lease is Some(lease) {
      // The first admission check for Network is read-only. Recheck the
      // epoch after the asynchronous reply, including any intervening reap.
      if request.target is Network &&
        answer is Unavailable &&
        allowed() &&
        network is Running(pid, _, _) &&
        manager is Running(_, _, _) &&
        @profile.ControlPeer::connect() is Some(probe) {
        if probe.root_process_id() == Some(pid) && probe.send(b"settled") {
          self.probe = Some((probe, request.request()))
          self.deadline = now + 1000L
          self.expires = self.deadline
          self.lease = Some(lease)
          return (manager, network)
        }
        probe.close()
      }
      if answer is Accepted {
        self.lease = Some(lease)
        self.expires = now + 10000L
      } else {
        lease.close()
      }
    }
    (answer, next_manager, next_network)
  } catch {
    _ => (Invalid, manager, network)
  }
  ignore(peer.send(@utf8.encode(answer.wire())))
  self.release()
  (next_manager, next_network)
}
