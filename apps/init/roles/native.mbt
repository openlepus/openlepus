///|
/// This slot and its private worker socket outlive a controller session.
/// Only the supervisor reaps a PID. A new controller starts at generation 1.
priv struct NativeSlot {
  mut owner : Int32
  mut controller : @profile.Inbox?
  mut worker : @init.Worker
  mut child : @profile.Inbox?
  mut binding : @profile.DhcpPlan?
  mut recovery_due : Int64
  mut recovered : Bool
  mut pending : Int64?
  mut generation : Int64
}

///|
fn NativeSlot::disconnect(self : NativeSlot, now : Int64) -> Unit {
  guard self.controller is Some(channel) else { return }
  channel.close()
  self.controller = None
  self.pending = None
  if self.recovered {
    self.worker.disconnect(now)
  } else {
    self.worker.retire(now)
  }
}

///|
fn NativeSlot::start(self : NativeSlot, controller : @init.Launch) -> Int32 {
  guard self.controller is None && !self.worker.draining() else { return -16 }
  guard @profile.Inbox::channel() is Some(channel) else { return -5 }
  let pid = controller.spawn(sender=channel.sender())
  channel.seal()
  if pid <= 1 {
    channel.close()
    return pid
  }
  self.owner = pid
  self.worker = self.worker.successor()
  self.controller = Some(channel)
  self.generation = 0L
  pid
}

///|
fn NativeSlot::spawn(self : NativeSlot, program : @init.Launch) -> Int32 {
  guard self.binding is Some(plan) &&
    self.child is None &&
    @profile.Inbox::channel() is Some(channel) else {
    return -5
  }
  // Queue the only launch record before exec. No arbitrary arguments,
  // environment or path can be supplied by Network.
  guard @profile.DhcpMessage::Apply(1L, plan).send(channel.fd()) else {
    channel.close()
    return -5
  }
  let pid = program.spawn(sender=channel.sender())
  channel.seal()
  if pid > 1 {
    self.child = Some(channel)
    self.recovered = false
  } else {
    channel.close()
  }
  pid
}

///|
/// Network serializes commands. A timed out apply can be superseded by
/// cleanup. Never allow a deferred reply to acknowledge a different request.
fn NativeSlot::drain(self : NativeSlot, now : Int64) -> Bool {
  guard self.controller is Some(channel) else { return false }
  for _ in 0..<16 {
    let (generation, plan) = match @profile.DhcpMessage::receive(channel.fd()) {
      Idle => return true
      Apply(g, binding) => (g, Some(binding))
      Disable(g) => (g, None)
      Closed | Observed(_, _) => {
        self.disconnect(now)
        return false
      }
    }
    guard generation > self.generation else { continue }
    // Only a previously verified instance with its private endpoint still
    // open may satisfy a new controller. A stale queued reply is not proof.
    let matching = self.recovered &&
      self.binding == plan &&
      self.child is Some(peer) &&
      @profile.DhcpMessage::receive(peer.fd()) is Idle
    if self.worker.select(generation, plan is Some(_), now, matching~) {
      self.generation = generation
      self.pending = Some(generation)
      self.binding = plan
      if !matching || generation != 1L {
        self.recovered = false
      }
    }
  }
  false
}

///|
fn NativeSlot::poll(self : NativeSlot, now : Int64) -> @init.Watch {
  let ready = self.drain(now)
  let mut timeout = self.worker.poll(now, ready~, start=program => {
    self.recovery_due = now + 1500L
    self.spawn(program)
  })
  let pid = self.worker.pid()
  if self.worker.running() &&
    self.child is Some(channel) &&
    !self.recovered &&
    self.binding is Some(_) {
    match @profile.DhcpMessage::receive(channel.fd()) {
      Observed(1L, actual) if now < self.recovery_due &&
        pid == actual &&
        pid > 1 => self.recovered = true
      Idle if now < self.recovery_due => {
        let wait = (self.recovery_due - now).to_int().min(20)
        if timeout < 0 || timeout > wait {
          timeout = wait
        }
      }
      _ => {
        channel.close()
        self.child = None
        self.worker.failed_start()
      }
    }
  }
  if ready &&
    self.controller is Some(channel) &&
    self.pending is Some(g) &&
    (
      (self.binding is None && pid == 0) ||
      (self.binding is Some(_) && self.recovered && self.worker.running())
    ) {
    if !@profile.DhcpMessage::Observed(g, pid).send(channel.fd()) {
      self.disconnect(now)
      timeout = 0
    }
    self.pending = None
  }
  let fd = self.controller.map(c => c.fd()).unwrap_or(-1)
  if !ready && fd >= 0 {
    timeout = 0
  }
  { fd, timeout, draining: fd < 0 && self.worker.draining(), }
}

///|
fn NativeSlot::new() -> NativeSlot {
  {
    owner: 0,
    controller: None,
    worker: @init.Worker::new(launch(@profile.NativeDhcp.spec(Dhcp))),
    child: None,
    binding: None,
    recovery_due: 0L,
    recovered: false,
    pending: None,
    generation: 0L,
  }
}

///|
fn native_workers() -> @init.Workers {
  let slot = NativeSlot::new()
  {
    start: controller => slot.start(controller),
    reaped: (pid, now) => {
      if pid == slot.owner {
        slot.disconnect(now)
      }
      if pid == slot.worker.pid() {
        if slot.child is Some(channel) {
          channel.close()
        }
        slot.child = None
        slot.recovered = false
      }
      slot.worker.reaped(pid, now)
    },
    poll: now => slot.poll(now),
    stop: now => {
      slot.disconnect(now)
      slot.worker.retire(now)
    },
  }
}
