///|
/// Publish a new generation only after the normal launch handshake. Retain
/// the child handle so a reused PID cannot stand in for the reviewed worker.
priv struct ForegroundSlot {
  mut epoch : UInt64
  mut process : @process.Process?
}

///|
fn ForegroundSlot::new() -> ForegroundSlot {
  { epoch: 0UL, process: None, }
}

///|
fn ForegroundSlot::started(
  self : ForegroundSlot,
  child : @process.Process,
) -> Unit {
  self.epoch += 1UL
  self.process = Some(child)
}

///|
fn ForegroundSlot::available(self : ForegroundSlot, allowed : Bool) -> UInt64? {
  guard allowed && self.process is Some(child) else { return None }
  try {
    if child.try_wait() is None {
      Some(self.epoch)
    } else {
      None
    }
  } catch {
    _ => None
  }
}

///|
/// Recheck both role and task after pinning the process. Reaping is mandatory
/// even if the old worker removed its PID file before closing the listener.
async fn ForegroundSlot::retire(
  self : ForegroundSlot,
  identify : async () -> Int32?,
) -> Unit {
  guard self.process is Some(child) &&
    @linux.Process::open(child.pid) is Some(handle) else {
    fail("worker gone")
  }
  defer handle.close()
  guard identify() == Some(child.pid) &&
    child.try_wait() is None &&
    !@async.is_being_cancelled() &&
    handle.send(Terminate) else {
    fail("worker identity changed")
  }
  self.process = None
  @async.protect_from_cancel(() => {
    if @async.with_timeout_opt(1000, () => child.wait()) is None {
      ignore(handle.send(Kill))
      ignore(@async.with_timeout(2000, () => child.wait()))
    }
  })
}

///|
async fn Wired::restart_foreground(
  self : Wired,
  owner : Persistence[@model.Settings],
  gate : @service.RestartGate,
  request : @service.RestartRequest,
) -> @service.RestartAdmission {
  let (slot, daemon) : (ForegroundSlot, Daemon) = match request.target {
    Https => (self.https, Httpd)
    Ntp => (self.ntp, Ntpd)
    _ => return Unavailable
  }
  let decision = gate.admit(
    request,
    epoch=slot.epoch,
    available=slot.available(owner.can_apply()) is Some(_) &&
      owner.trial is Confirmed(_),
  )
  guard decision is Accepted else { return decision }
  let result : @service.RestartResult = try {
    guard owner.trial is Confirmed(settings) else {
      fail("unconfirmed settings")
    }
    slot.retire(() => daemon.pid())
    guard !@async.is_being_cancelled() else { fail("controller stopping") }
    if request.target is Https {
      self.start_httpd(settings)
    } else {
      self.start_ntp(settings)
    }
    RestartSucceeded
  } catch {
    err if @async.is_being_cancelled() => {
      ignore(gate.finish(request, RestartFailed))
      raise err
    }
    _ => RestartFailed
  }
  guard gate.finish(request, result) else { fail("lost foreground restart") }
  Finished(result)
}
