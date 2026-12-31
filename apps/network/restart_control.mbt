///|
/// One authenticated local peer at a time. Idle peers and responses are
/// bounded; a dropped response can be retried using the same operation ID.
priv struct RestartControl {
  listener : @roles.ControlListener
  gate : @service.RestartGate
  generation : String
  mut peer : @roles.ControlPeer?
  mut deadline : Int64
}

///|
async fn RestartControl::open() -> RestartControl? {
  guard @roles.ControlListener::open() is Some(listener) else { return None }
  let generation = @router.new_id() catch {
    err if @async.is_being_cancelled() => {
      listener.close()
      raise err
    }
    _ => {
      listener.close()
      return None
    }
  }
  guard @service.RestartGate::new(generation) is Some(gate) else {
    listener.close()
    return None
  }
  Some({ listener, gate, generation, peer: None, deadline: 0L, })
}

///|
fn RestartControl::release(self : RestartControl) -> Unit {
  if self.peer is Some(peer) {
    peer.close()
  }
  self.peer = None
  self.deadline = 0L
}

///|
fn RestartControl::close(self : RestartControl) -> Unit {
  self.release()
  self.listener.close()
}

///|
fn RestartControl::receive(self : RestartControl) -> Bytes? raise {
  if self.peer is Some(_) && @async.now() >= self.deadline {
    self.release()
  }
  if self.peer is None {
    if self.listener.accept() is Some(peer) {
      self.peer = Some(peer)
      self.deadline = @async.now() + 2000L
    }
  }
  guard self.peer is Some(peer) else { return None }
  match peer.receive() {
    ControlIdle => None
    ControlPacket(packet) => Some(packet)
    ControlClosed | ControlInvalid => {
      self.release()
      None
    }
  }
}

///|
fn RestartControl::reply(self : RestartControl, text : String) -> Unit {
  if self.peer is Some(peer) {
    ignore(peer.send(@utf8.encode(text)))
  }
  self.release()
}

///|
fn Wired::restart_snapshot(
  self : Wired,
  owner : Persistence[@model.Settings],
  generation : String,
) -> String raise {
  fn epoch(
    runtime : @service.Runtime[
      (@service.Subnet, @service.Role),
      @model.Condition,
    ],
    role : @service.Role,
  ) -> UInt64? {
    if self.services.layout != Split ||
      !owner.can_apply() ||
      self.services.writing {
      return None
    }
    let snapshot = runtime.snapshot()
    if self.services.replacement is Some(pending) &&
      pending.instance.role == role &&
      pending.retired {
      Some(pending.instance.epoch)
    } else if snapshot.running {
      Some(snapshot.epoch)
    } else {
      None
    }
  }
  let body : @service.RestartSnapshot = {
    owner: generation,
    lan_dhcp: epoch(self.services.dhcp, Dhcp),
    lan_dns: epoch(self.services.dns, Dns),
    https: self.https.available(owner.can_apply()),
    ntp: self.ntp.available(owner.can_apply()),
  }
  body.encode()
}

///|
async fn RestartControl::poll(
  self : RestartControl,
  ports : Wired,
  owner : Persistence[@model.Settings],
) -> Unit {
  guard self.receive() is Some(packet) else { return }
  if packet == b"settled" {
    // Check the inboxes first. A request removed during this read has
    // already updated the in-memory trial. PID 1 excludes new submissions.
    let settled = try
      !@router.wired.pending() &&
      !@router.wired.confirming() &&
      !@router.wireless.pending() &&
      !@router.wireless.confirming() &&
      owner.can_apply() &&
      !ports.services.writing &&
      ports.services.replacement is None &&
      (
        radio_owner.val is None ||
        (radio_owner.val is Some(radio) && radio.can_apply())
      )
    catch {
      err if @async.is_being_cancelled() => raise err
      _ => false
    }
    self.reply(if settled { "settled" } else { "unavailable" })
    return
  }
  if packet == b"snapshot" {
    if @roles.supervised_lan() is Some(fd) {
      ports.refresh_endpoints(fd)
    }
    self.reply(ports.restart_snapshot(owner, self.generation))
    return
  }
  let result = try {
    let text = @utf8.decode(packet[:])
    if text.has_prefix("result ") {
      let request = @service.RestartRequest::decode(text[7:].to_owned())
      // A query cannot admit a new operation even if the slot was evicted.
      return self.reply(
        self.gate.admit(request, epoch=request.epoch, available=false).wire(),
      )
    }
    let request = @service.RestartRequest::decode(text)
    let lease = match @roles.ChangeLease::acquire() {
      Acquired(lease) => lease
      Busy => return self.reply("busy")
      Unavailable => return self.reply("unavailable")
    }
    defer lease.close()
    guard !@router.changes_blocked() else { return self.reply("unavailable") }
    match request.target {
      Https | Ntp => ports.restart_foreground(owner, self.gate, request)
      _ => ports.request_lan_restart(owner, self.gate, request)
    }
  } catch {
    err if @async.is_being_cancelled() => raise err
    _ => Invalid
  }
  self.reply(result.wire())
}
