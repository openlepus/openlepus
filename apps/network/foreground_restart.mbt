///|
/// Publish a new generation only after the normal launch handshake. Retain
/// the child handle so a reused PID cannot stand in for the reviewed worker.
priv struct ForegroundSlot {
  mut epoch : UInt64
  mut process : @process.Process?
  mut request : Int64
  mut supervised : (Int32, Int64)?
}

///|
fn ForegroundSlot::new() -> ForegroundSlot {
  { epoch: 0UL, process: None, request: 0L, supervised: None, }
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
  if allowed && self.supervised is Some(_) {
    return Some(self.epoch)
  }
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
  close_pipes~ : Bool = false,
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
  if close_pipes {
    child.stdin.close()
    child.stdout.close()
  }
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
    if @roles.supervised_lan() is Some(fd) {
      guard slot.supervised is Some((pid, token)) && daemon.pid() == Some(pid) else {
        fail("worker identity changed")
      }
      let role : @roles.Endpoint = if request.target is Https {
        Https
      } else {
        Clock
      }
      self.endpoint(fd, role, Replace(token, pid))
    } else {
      slot.retire(() => daemon.pid(), close_pipes=request.target is Ntp)
      guard !@async.is_being_cancelled() else { fail("controller stopping") }
      if request.target is Https {
        self.start_httpd(settings)
      } else {
        self.start_ntp(settings)
      }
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

///|
/// The private socket belongs to the controller, not to the requesting
/// client. Replies from cancelled transactions cannot satisfy a new request.
async fn Wired::endpoint(
  self : Wired,
  fd : Int32,
  role : @roles.Endpoint,
  action : @roles.EndpointAction,
) -> Unit {
  let (slot, daemon) : (ForegroundSlot, Daemon) = match role {
    Https => (self.https, Httpd)
    Clock => (self.ntp, Ntpd)
  }
  @async.with_timeout(WIRED_APPLY_MS, () => {
    self.services.supervisor.acquire()
    defer self.services.supervisor.release()
    slot.request += 1L
    let g = slot.request
    if action is (Stop | Replace(_, _)) {
      slot.supervised = None
    }
    guard @roles.NativeMessage::Endpoint(g, role, action).send(fd) else {
      fail("supervisor busy")
    }
    for ;; {
      match @roles.NativeMessage::receive(fd) {
        Idle => @async.sleep(10)
        Observed(n, _) if n <= self.services.dhcp_generation => continue
        Resolved(n, _, _) | DisableDns(n) if n <= self.services.dns_generation =>
          continue
        Endpoint(n, target, Ready(_)) if target != role || n < g => continue
        Endpoint(n, target, Ready(pid)) if target == role && n == g => {
          if action is Stop {
            guard pid == 0 else { fail("worker still running") }
          } else {
            guard pid > 1 && daemon.pid() == Some(pid) else {
              fail("unverified endpoint")
            }
            if slot.supervised.map(pair => pair.0) != Some(pid) {
              slot.epoch += 1UL
            }
            slot.supervised = Some((pid, g))
          }
          return
        }
        _ => fail("unexpected endpoint response")
      }
    }
  })
}

///|
/// Never publish a stale restart epoch after PID 1 has replaced a worker.
/// Query on demand, without introducing a periodic controller wakeup.
async fn Wired::refresh_endpoints(self : Wired, fd : Int32) -> Unit {
  for
    (slot, daemon, role) in [
      (self.https, Daemon::Httpd, @roles.Https),
      (self.ntp, Ntpd, Clock),
    ] {
    if slot.request == 0L {
      continue
    }
    let pid = daemon.pid() catch {
      err if @async.is_being_cancelled() => raise err
      _ => None
    }
    if pid != slot.supervised.map(pair => pair.0) {
      slot.supervised = None
      if pid is Some(_) {
        @async.with_timeout(250, () => self.endpoint(fd, role, Inspect)) catch {
          err if @async.is_being_cancelled() => raise err
          _ => ()
        }
      }
    }
  }
}
