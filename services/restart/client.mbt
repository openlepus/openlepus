///|
/// A lost response is not evidence that the service did or did not restart.
#derive(Eq, Debug)
pub(all) enum ClientResult {
  Result(@service.RestartAdmission)
  NoOwner
  Unknown
}

///|
async fn exchange(
  packet : Bytes,
  endpoint~ : @roles.ControlEndpoint = NetworkControl,
) -> String? {
  guard @roles.ControlPeer::connect_for(endpoint) is Some(peer) else {
    return None
  }
  defer peer.close()
  guard peer.send(packet) else { return None }
  let response = @async.with_timeout_opt(1500, () => {
    for ;; {
      match peer.receive() {
        ControlPacket(value) => return @utf8.decode(value[:])
        ControlIdle => @async.sleep(25)
        ControlClosed | ControlInvalid => fail("control response unavailable")
      }
    }
    ""
  }) catch {
    err if @async.is_being_cancelled() => raise err
    _ => None
  }
  response
}

///|
/// The supervisor owns this observation even when the manager is restarting.
pub async fn observe_supervisor() -> @service.SupervisorRestartSnapshot? {
  @async.with_timeout_opt(3000, () => {
    for ;; {
      if exchange(b"snapshot", endpoint=SupervisorControl) is Some(text) {
        return @service.SupervisorRestartSnapshot::decode(text)
      }
      @async.sleep(100)
    }
    fail("supervisor unavailable")
  }) catch {
    err if @async.is_being_cancelled() => raise err
    _ => None
  }
}

///|
/// A role calls this only after checking its own readiness. PID 1 accepts it
/// only from the kernel-identified supervised replacement process.
pub async fn notify_supervisor_ready() -> Bool {
  exchange(b"ready", endpoint=SupervisorControl) == Some("confirmed")
}

///|
/// Send at most one command. A read-only result request can never initiate
/// replacement, including after the supervisor has evicted its result.
pub async fn supervisor_request(
  intent : @service.SupervisorRestartIntent,
  query~ : Bool,
) -> ClientResult {
  guard intent.target is (Manager | Network) else { return Result(Invalid) }
  let body = intent.encode() catch { _ => return Result(Invalid) }
  let packet = @utf8.encode(if query { "result " + body } else { body })
  guard exchange(packet, endpoint=SupervisorControl) is Some(text) &&
    @service.RestartAdmission::from_wire(text) is Some(answer) else {
    return Unknown
  }
  if query && !(answer is (Pending | Finished(_))) {
    return Unknown
  }
  Result(answer)
}

///|
async fn restart_supervised(target : @service.RestartTarget) -> ClientResult {
  guard observe_supervisor() is Some(snapshot) else { return NoOwner }
  let selected = if target is Manager {
    snapshot.manager
  } else {
    snapshot.network
  }
  guard selected is Some(epoch) else { return Result(Unavailable) }
  let intent : @service.SupervisorRestartIntent = {
    owner: snapshot.owner,
    target,
    epoch,
    operation: @router.new_id(),
  }
  match supervisor_request(intent, query=false) {
    Result(Accepted | Pending) | Unknown => wait_supervised(intent)
    outcome => outcome
  }
}

///|
pub async fn wait_supervised(
  intent : @service.SupervisorRestartIntent,
) -> ClientResult {
  @async.with_timeout_opt(12000, () => {
    for ;; {
      @async.sleep(150)
      match supervisor_request(intent, query=true) {
        Result(Pending) | Unknown => ()
        result => return result
      }
    }
    Unknown
  }).unwrap_or(Unknown)
}

///|
/// The snapshot is an observation, not an authorization.
pub async fn observe() -> @service.RestartSnapshot? {
  @async.with_timeout_opt(3000, () => {
    for ;; {
      if exchange(b"snapshot") is Some(text) {
        return @service.RestartSnapshot::decode(text)
      }
      @async.sleep(100)
    }
    fail("restart owner unavailable")
  }) catch {
    err if @async.is_being_cancelled() => raise err
    _ => None
  }
}

///|
/// The caller supplies the reviewed owner and role epoch. Authentication is
/// separate; changing an owner after review makes the request stale.
pub async fn restart_observed(intent : @service.RestartIntent) -> ClientResult {
  guard intent.target is (LanDhcp | LanDns | Https | Ntp) else {
    return Result(Unavailable)
  }
  let operation = match intent.operation {
    Some(id) => id
    None => @router.new_id()
  }
  let request : @service.RestartRequest = {
    owner: intent.owner,
    operation,
    target: intent.target,
    epoch: intent.epoch,
  }
  let packet = @utf8.encode(request.encode())
  let outcome = @async.with_timeout_opt(13000, () => {
    let mut next = packet
    for ;; {
      if exchange(next) is Some(text) &&
        @service.RestartAdmission::from_wire(text) is Some(answer) {
        match answer {
          Accepted | Pending => ()
          Finished(_) => return Some(answer)
          _ => return if next == packet { Some(answer) } else { None }
        }
      }
      next = b"result " + packet
      @async.sleep(100)
    }
    None
  })
  match outcome {
    Some(Some(answer)) => Result(answer)
    _ => Unknown
  }
}

///|
/// The HTTPS worker carries its own restart response. Only the exact recorded
/// result may resolve a disconnected browser's request.
pub async fn worker_result(intent : @service.RestartIntent) -> ClientResult {
  guard intent.target is Https && intent.operation is Some(_) else {
    return Result(Invalid)
  }
  let packet = b"result " + @utf8.encode(intent.encode())
  guard exchange(packet) is Some(text) &&
    @service.RestartAdmission::from_wire(text) is Some(Finished(result)) else {
    return Unknown
  }
  Result(Finished(result))
}

///|
/// Only the selected role is submitted. This client never authorizes a
/// Web operator; callers must enforce that policy before invoking the API.
pub async fn restart(target : @service.RestartTarget) -> ClientResult {
  if target is (Manager | Network) {
    return restart_supervised(target)
  }
  guard target is (LanDhcp | LanDns | Https | Ntp) else {
    return Result(Unavailable)
  }
  let snapshot = observe()
  guard snapshot is Some(snapshot) else { return NoOwner }
  let epoch = match target {
    LanDhcp => snapshot.lan_dhcp
    LanDns => snapshot.lan_dns
    Https => snapshot.https
    Ntp => snapshot.ntp
    _ => None
  }
  guard epoch is Some(epoch) else { return Result(Unavailable) }
  restart_observed({ owner: snapshot.owner, target, epoch, operation: None, })
}
