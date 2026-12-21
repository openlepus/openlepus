///|
/// PID 1 keeps freshness and the bounded result slot across manager restarts.
/// This state authenticates neither the peer nor the operator.
priv struct SupervisorRequests {
  generation : String
  gate : @service.RestartGate
  mut manager_instance : (Int32, Int64)?
  mut network_instance : (Int32, Int64)?
  mut manager_epoch : UInt64
  mut network_epoch : UInt64
  mut pending : @service.RestartRequest?
}

///|
fn SupervisorRequests::new(generation : String) -> SupervisorRequests? {
  guard @service.RestartGate::new(generation) is Some(gate) else { return None }
  Some({
    generation,
    gate,
    manager_instance: None,
    network_instance: None,
    manager_epoch: 0UL,
    network_epoch: 0UL,
    pending: None,
  })
}

///|
fn SupervisorRequests::snapshot(
  self : SupervisorRequests,
) -> @service.SupervisorRestartSnapshot {
  {
    owner: self.generation,
    manager: self.epoch(Manager),
    network: self.epoch(Network),
  }
}

///|
fn running_instance(service : Child) -> (Int32, Int64)? {
  match service {
    Running(pid, started, _) if pid > 1 => Some((pid, started))
    _ => None
  }
}

///|
/// A new supervised instance gets a new opaque epoch, even if the kernel
/// later reuses its PID. Replacing or stopping is never advertised as ready.
fn SupervisorRequests::observe(
  self : SupervisorRequests,
  manager : Child,
  network : Child,
) -> Unit {
  let current_manager = running_instance(manager)
  if current_manager != self.manager_instance {
    self.manager_instance = current_manager
    if current_manager is Some(_) {
      self.manager_epoch += 1UL
    }
  }
  let current_network = running_instance(network)
  if current_network != self.network_instance {
    self.network_instance = current_network
    if current_network is Some(_) {
      self.network_epoch += 1UL
    }
  }
}

///|
fn SupervisorRequests::epoch(
  self : SupervisorRequests,
  target : @service.RestartTarget,
) -> UInt64? {
  match target {
    Manager if self.manager_instance is Some(_) => Some(self.manager_epoch)
    Network if self.network_instance is Some(_) => Some(self.network_epoch)
    _ => None
  }
}

///|
/// Must run only after peer/operator authorization and under PID 1's event
/// loop. `safe` is supplied by the owner after checking trial and shutdown.
/// The caller signals exactly the returned old child only after Accepted.
fn SupervisorRequests::admit(
  self : SupervisorRequests,
  request : @service.RestartRequest,
  manager : Child,
  network : Child,
  safe~ : Bool,
  now~ : Int64,
) -> (@service.RestartAdmission, Child, Child) {
  self.observe(manager, network)
  guard request.target is (Manager | Network) else {
    return (Unavailable, manager, network)
  }
  let current = self.epoch(request.target)
  let ready = safe &&
    current is Some(_) &&
    self.manager_instance is Some(_) &&
    self.network_instance is Some(_)
  let decision = self.gate.admit(
    request,
    epoch=current.unwrap_or(request.epoch),
    available=ready,
  )
  guard decision is Accepted else { return (decision, manager, network) }
  let selected = if request.target is Manager { manager } else { network }
  let replacement = selected.request(Retire, now)
  if !(replacement is Stopping(_, _, Retire)) {
    ignore(self.gate.finish(request, RestartFailed))
    return (Finished(RestartFailed), manager, network)
  }
  self.pending = Some(request)
  if request.target is Manager {
    self.manager_instance = None
    (Accepted, replacement, network)
  } else {
    self.network_instance = None
    (Accepted, manager, replacement)
  }
}

///|
/// PID 1 calls this only after independent readiness is established for the
/// replacement. Merely forking or reaping the old PID is not success.
fn SupervisorRequests::complete(
  self : SupervisorRequests,
  manager : Child,
  network : Child,
  ready~ : Bool,
) -> Bool {
  self.observe(manager, network)
  guard ready &&
    self.pending is Some(request) &&
    self.epoch(request.target) is Some(epoch) &&
    epoch > request.epoch else {
    return false
  }
  guard self.gate.finish(request, RestartSucceeded) else { return false }
  self.pending = None
  true
}

///|
/// A readiness notification is meaningful only when it comes from the exact
/// replacement child, as identified by the kernel on the accepted socket.
fn SupervisorRequests::complete_from_peer(
  self : SupervisorRequests,
  manager : Child,
  network : Child,
  peer_pid : Int32,
) -> Bool {
  guard self.pending is Some(request) && peer_pid > 1 else { return false }
  let selected = if request.target is Manager { manager } else { network }
  guard selected is Running(pid, _, _) && pid == peer_pid else { return false }
  self.complete(manager, network, ready=true)
}

///|
/// Shutdown or a proven launch failure terminates the in-memory request;
/// a lost connection alone must never be reported as a failure.
fn SupervisorRequests::fail(self : SupervisorRequests) -> Bool {
  guard self.pending is Some(request) &&
    self.gate.finish(request, RestartFailed) else {
    return false
  }
  self.pending = None
  true
}
