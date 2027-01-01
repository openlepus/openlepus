///|
/// One nonblocking controller inbox, separate private worker endpoints.
/// Each slot survives controller replacement with its original hold deadline.
priv struct NativeSession {
  mut owner : Int32
  mut controller : @profile.Inbox?
  dhcp : NativeSlot
  dns : NativeSlot
  https : NativeSlot
  clock : NativeSlot
  slots : Array[NativeSlot]
}

///|
priv struct NativeSlot {
  mut worker : @init.Worker
  mut child : @profile.Inbox?
  mut binding : @profile.NativeMessage?
  mut recovery_due : Int64
  mut recovered : Bool
  mut pending : Int64?
  mut generation : Int64
  mut lease : @profile.ResolverSnapshot
  mut sources : @profile.TimeSources?
  mut sequence : Int64
  mut acknowledged : Int64
}

///|
fn NativeSession::disconnect(self : NativeSession, now : Int64) -> Unit {
  guard self.controller is Some(channel) else { return }
  channel.close()
  self.controller = None
  for slot in self.slots {
    slot.pending = None
    if slot.recovered {
      slot.worker.disconnect(now)
      // The LAN binding can outlive Network. Its unconfirmed WAN cannot.
      if slot.binding is Some(Serve(_, { resolver: FromLease, .. })) &&
        slot.lease.pair.primary is Some(_) {
        slot.inspect(now, install=withdrawn(slot.lease.generation + 1UL))
      }
      if slot.sources is Some(set) && !set.addresses.is_empty() {
        slot.publish_time([], now)
      }
    } else {
      slot.sources = None
      slot.worker.retire(now)
    }
  }
}

///|
fn NativeSession::draining(self : NativeSession) -> Bool {
  self.slots.any(slot => {
    slot.worker.draining() ||
    (slot.worker.running() && !slot.recovered && slot.child is Some(_))
  })
}

///|
fn NativeSession::start(
  self : NativeSession,
  controller : @init.Launch,
) -> Int32 {
  guard self.controller is None && !self.draining() else { return -16 }
  guard @profile.Inbox::channel() is Some(channel) else { return -5 }
  let pid = controller.spawn(sender=channel.sender())
  channel.seal()
  if pid <= 1 {
    channel.close()
    return pid
  }
  self.owner = pid
  for slot in self.slots {
    slot.worker = slot.worker.successor()
    slot.generation = 0L
    slot.acknowledged = 0L
  }
  self.controller = Some(channel)
  pid
}

///|
fn NativeSlot::spawn(self : NativeSlot, program : @init.Launch) -> Int32 {
  guard self.binding is Some(plan) &&
    self.child is None &&
    @profile.Inbox::channel() is Some(channel) else {
    return -5
  }
  guard plan.send(channel.fd()) else {
    channel.close()
    return -5
  }
  let pid = program.spawn(sender=channel.sender())
  channel.seal()
  if pid > 1 {
    self.child = Some(channel)
    self.recovered = false
    self.acknowledged = 0L
    self.lease = withdrawn(1UL)
    self.sequence = 1L
    self.sources = self.sources.map(set => { ..set, revision: 0UL, })
  } else {
    channel.close()
  }
  pid
}

///|
/// Normalize each launch record to the worker's first generation. Never
/// consume a worker reply for a stale controller command.
fn NativeSlot::select(
  self : NativeSlot,
  g : Int64,
  plan : @profile.NativeMessage?,
  now : Int64,
) -> Unit {
  guard g > self.generation else { return }
  let matching = g == 1L &&
    self.recovered &&
    self.binding == plan &&
    self.child is Some(peer) &&
    @profile.NativeMessage::receive(peer.fd()) is Idle
  guard self.worker.select(g, plan is Some(_), now, matching~) else { return }
  self.acknowledged = 0L
  self.generation = g
  self.pending = Some(g)
  self.binding = plan
  self.recovered = matching
  if matching && plan is Some(Serve(_, _)) {
    self.inspect(now)
  }
}

///|
fn withdrawn(generation : UInt64) -> @profile.ResolverSnapshot {
  { generation, pair: { primary: None, alternate: None, }, }
}

///|
fn NativeSlot::inspect(
  self : NativeSlot,
  now : Int64,
  install? : @profile.ResolverSnapshot,
) -> Unit {
  self.recovered = false
  self.sequence += 1L
  self.recovery_due = now + 1500L
  if install is Some(next) {
    self.lease = next
  }
  guard self.child is Some(peer) &&
    @profile.inspect_dns(peer.fd(), self.sequence, install?) else {
    self.worker.failed_start()
    return
  }
}

///|
// DNS and clock updates require the last acknowledged selection on
// this controller connection and the same live worker.
fn NativeSlot::accepts_update(
  self : NativeSlot,
  g : Int64,
  token : Int64,
  pid : Int32,
) -> Bool {
  self.recovered &&
  self.worker.running() &&
  self.worker.pid() == pid &&
  token > 0L &&
  self.acknowledged == token &&
  token == self.generation &&
  g > token
}

///|
fn NativeSlot::install(
  self : NativeSlot,
  g : Int64,
  token : Int64,
  pid : Int32,
  next : @profile.ResolverSnapshot,
  now : Int64,
) -> Unit {
  guard self.binding is Some(Serve(_, { resolver: FromLease, .. })) &&
    self.accepts_update(g, token, pid) &&
    next.generation == self.lease.generation + 1UL else {
    return
  }
  self.generation = g
  self.acknowledged = 0L
  self.pending = Some(g)
  self.inspect(now, install=next)
}

///|
/// A new instance has no installed revision. Reapply the selected sources
/// only after its initial readiness packet. Never transfer them to another owner.
fn NativeSlot::publish_time(
  self : NativeSlot,
  addresses : Array[String],
  now : Int64,
) -> Unit {
  let next : @profile.TimeSources = {
    revision: self.sources.map(set => set.revision).unwrap_or(0UL) + 1UL,
    addresses,
  }
  self.sources = Some(next)
  self.recovered = false
  self.acknowledged = 0L
  self.recovery_due = now + 1500L
  guard self.child is Some(peer) && next.publish(peer.fd()) else {
    self.worker.failed_start()
    return
  }
}

///|
fn NativeSession::drain(self : NativeSession, now : Int64) -> Bool {
  guard self.controller is Some(channel) else { return false }
  for _ in 0..<16 {
    match @profile.NativeMessage::receive(channel.fd()) {
      Idle => return true
      Endpoint(g, role, action) => {
        let slot = match role {
          Https => self.https
          Clock => self.clock
        }
        match action {
          Start(address) => {
            if role == Clock && g > slot.generation && g != 1L {
              slot.sources = None
            }
            slot.select(g, Some(Endpoint(1L, role, Start(address))), now)
          }
          Stop => slot.select(g, None, now)
          Inspect =>
            if slot.generation > 0L &&
              g > slot.generation &&
              slot.binding is Some(_) {
              slot.generation = g
              slot.pending = Some(g)
            }
          Replace(token, pid) =>
            if slot.acknowledged == token &&
              slot.worker.pid() == pid &&
              slot.recovered {
              slot.select(g, slot.binding, now)
            }
          SetTime(token, pid, addresses) =>
            if role == Clock && slot.accepts_update(g, token, pid) {
              slot.generation = g
              slot.pending = Some(g)
              slot.publish_time(addresses, now)
            }
          Ready(_) => {
            self.disconnect(now)
            return false
          }
        }
      }
      Apply(g, plan) => self.dhcp.select(g, Some(Apply(1L, plan)), now)
      Serve(g, plan) => self.dns.select(g, Some(Serve(1L, plan)), now)
      Disable(g) => self.dhcp.select(g, None, now)
      InstallDns(g, token, pid, next) =>
        self.dns.install(g, token, pid, next, now)
      StalledDns(g, pid) =>
        // An old watchdog event cannot retire an unobserved successor.
        if self.dns.acknowledged == g &&
          self.dns.worker.pid() == pid &&
          self.dns.recovered {
          self.dns.acknowledged = 0L
          self.dns.recovered = false
          self.dns.worker.failed_start()
        }
      SnapshotDns(g) =>
        if self.dns.generation > 0L &&
          g > self.dns.generation &&
          self.dns.binding is Some(_) {
          self.dns.generation = g
          self.dns.pending = Some(g)
        }
      DisableDns(g) => self.dns.select(g, None, now)
      Closed | Observed(_, _) | Resolved(_, _, _) => {
        self.disconnect(now)
        return false
      }
    }
  }
  false
}

///|
fn NativeSlot::verified(
  self : NativeSlot,
  pid : Int32,
  message : @profile.NativeMessage,
) -> Bool {
  match (self.binding, message) {
    (Some(Endpoint(_, role, Start(_))), Endpoint(1L, received, Ready(actual))) =>
      role == received && actual == pid
    (Some(Apply(_, _)), Observed(1L, actual)) => pid == actual
    (Some(Serve(_, { resolver: Static(ip), .. })), Resolved(seq, worker, actual)
    ) =>
      seq == self.sequence &&
      worker == pid &&
      actual == @profile.ResolverSnapshot::fixed(ip)
    (Some(Serve(_, { resolver: FromLease, .. })), Resolved(seq, worker, actual)) =>
      seq == self.sequence && worker == pid && actual == self.lease
    _ => false
  }
}

///|
fn NativeSlot::poll(self : NativeSlot, now : Int64, ready : Bool) -> Int32 {
  let mut timeout = self.worker.poll(now, ready~, start=program => {
    self.recovery_due = now + 1500L
    self.spawn(program)
  })
  // A withdrawal still needs its readback after the controller has gone.
  if (
      ready ||
      self.sources is Some(_) ||
      self.binding is Some(Serve(_, { resolver: FromLease, .. }))
    ) &&
    self.worker.running() &&
    self.child is Some(channel) &&
    !self.recovered &&
    self.binding is Some(_) {
    let reply = match self.sources {
      Some(set) if set.revision > 0UL =>
        set.readback(channel.fd(), self.worker.pid())
      _ => @profile.NativeMessage::receive(channel.fd())
    }
    if now < self.recovery_due && self.verified(self.worker.pid(), reply) {
      if self.sources is Some({ revision: 0UL, addresses, }) &&
        !addresses.is_empty() {
        self.publish_time(addresses, now)
        return 0
      }
      self.recovered = true
    } else if now < self.recovery_due && reply is Idle {
      let wait = (self.recovery_due - now).to_int().min(20)
      if timeout < 0 || timeout > wait {
        timeout = wait
      }
    } else {
      channel.close()
      self.child = None
      self.worker.failed_start()
    }
  }
  timeout
}

///|
fn NativeSession::poll(self : NativeSession, now : Int64) -> @init.Watch {
  let ready = self.drain(now)
  let mut timeout = -1
  for slot in self.slots {
    let wait = slot.poll(now, ready && self.controller is Some(_))
    if wait >= 0 && (timeout < 0 || timeout > wait) {
      timeout = wait
    }
    let pid = slot.worker.pid()
    if ready &&
      self.controller is Some(channel) &&
      slot.pending is Some(g) &&
      (
        (slot.binding is None && pid == 0) ||
        (slot.binding is Some(_) && slot.recovered && slot.worker.running())
      ) {
      let reply : @profile.NativeMessage = match slot.binding {
        Some(Serve(_, { resolver: Static(ip), .. })) =>
          Resolved(g, pid, @profile.ResolverSnapshot::fixed(ip))
        Some(Serve(_, { resolver: FromLease, .. })) =>
          Resolved(g, pid, slot.lease)
        Some(Endpoint(_, role, _)) => Endpoint(g, role, Ready(pid))
        None if physical_equal(slot, self.https) => Endpoint(g, Https, Ready(0))
        None if physical_equal(slot, self.clock) => Endpoint(g, Clock, Ready(0))
        None if physical_equal(slot, self.dns) => DisableDns(g)
        _ => Observed(g, pid)
      }
      if !reply.send(channel.fd()) {
        self.disconnect(now)
        timeout = 0
      } else if pid > 1 {
        slot.acknowledged = g
      }
      slot.pending = None
    }
  }
  let fd = self.controller.map(c => c.fd()).unwrap_or(-1)
  if !ready && fd >= 0 {
    timeout = 0
  }
  { fd, timeout, draining: fd < 0 && self.draining(), }
}

///|
fn NativeSlot::new(role : @profile.Role) -> NativeSlot {
  NativeSlot::with_launch(launch(@profile.NativeLan.spec(role)))
}

///|
fn NativeSlot::with_launch(program : @init.Launch) -> NativeSlot {
  {
    worker: @init.Worker::new(program),
    child: None,
    binding: None,
    recovery_due: 0L,
    recovered: false,
    pending: None,
    generation: 0L,
    lease: withdrawn(1UL),
    sources: None,
    sequence: 0L,
    acknowledged: 0L,
  }
}

///|
fn NativeSession::new() -> NativeSession {
  let dhcp = NativeSlot::new(Dhcp)
  let dns = NativeSlot::new(Dns)
  let clock = NativeSlot::new(Ntp)
  let manager = launch(@profile.NativeLan.spec(Manager))
  let https = NativeSlot::with_launch({ ..manager, role: Some(@profile.HTTPD), })
  {
    owner: 0,
    controller: None,
    dhcp,
    dns,
    clock,
    https,
    slots: [dhcp, dns, https, clock],
  }
}

///|
fn native_workers() -> @init.Workers {
  let session = NativeSession::new()
  {
    start: controller => session.start(controller),
    reaped: (pid, now) => {
      if pid == session.owner {
        session.disconnect(now)
      }
      for slot in session.slots {
        if pid == slot.worker.pid() {
          if slot.child is Some(channel) {
            channel.close()
          }
          slot.child = None
          slot.acknowledged = 0L
          slot.recovered = false
        }
        slot.worker.reaped(pid, now)
      }
    },
    poll: now => session.poll(now),
    stop: now => {
      session.disconnect(now)
      for slot in session.slots {
        slot.worker.retire(now)
      }
    },
  }
}
