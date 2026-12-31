///|
/// PID 1 owns the two LAN fixtures. A controller owns only its private
/// command socket and the generation space of that session.
priv struct Session {
  owner : Int32
  inbox : @profile.Inbox
  dhcp : @init.Worker
  dns : @init.Worker
}

///|
fn Session::retire(self : Session, now : Int64) -> Unit {
  self.inbox.close()
  self.dhcp.retire(now)
  self.dns.retire(now)
}

///|
fn Session::disconnect(self : Session, now : Int64) -> Unit {
  guard self.inbox.fd() >= 0 else { return }
  self.inbox.close()
  self.dhcp.disconnect(now)
  self.dns.disconnect(now)
}

///|
fn Session::reaped(self : Session, pid : Int32, now : Int64) -> Unit {
  if pid == self.owner {
    self.disconnect(now)
  }
  self.dhcp.reaped(pid, now)
  self.dns.reaped(pid, now)
}

///|
fn Session::update(
  self : Session,
  intent : @profile.Intent,
  now : Int64,
) -> Unit {
  let worker = match intent.role {
    Dhcp => self.dhcp
    Dns => self.dns
    Network | Manager | Ntp => return
  }
  let event = if worker.select(intent.generation, intent.enabled, now) {
    "intent"
  } else {
    "stale"
  }
  println(
    "init: \{event} role=\{intent.role.argument()} subnet=lan generation=\{intent.generation} enabled=\{intent.enabled}",
  )
}

///|
/// Never launch a retry while a newer disable could be queued. Bound each
/// pass, returning to ppoll for power signals and waitpid between batches.
fn Session::drain(self : Session, now : Int64) -> Bool {
  guard self.inbox.fd() >= 0 else { return false }
  for _ in 0..<16 {
    match self.inbox.receive() {
      Idle => return true
      Closed => {
        self.disconnect(now)
        return false
      }
      Update(intent) => self.update(intent, now)
    }
  }
  false
}

///|
fn Session::poll(self : Session, now : Int64) -> @init.Watch {
  let ready = self.drain(now)
  let a = self.dhcp.poll(now, ready~)
  let b = self.dns.poll(now, ready~)
  let fd = self.inbox.fd()
  let timeout = if !ready && fd >= 0 {
    0
  } else if a < 0 || (b >= 0 && b < a) {
    b
  } else {
    a
  }
  let draining = fd < 0 && (self.dhcp.draining() || self.dns.draining())
  { fd, timeout, draining, }
}

///|
fn workers(layout : @profile.Layout) -> @init.Workers {
  let mut current : Session? = None
  {
    start: controller => {
      if current is Some(old) &&
        (old.inbox.fd() >= 0 || old.dhcp.draining() || old.dns.draining()) {
        return -16 // EBUSY
      }
      guard @profile.Inbox::open() is Some(inbox) else { return -5 }
      let pid = controller.spawn(sender=inbox.sender())
      inbox.seal()
      guard pid > 1 else {
        inbox.close()
        return pid
      }
      let (dhcp, dns) = match current {
        Some(old) => (old.dhcp.successor(), old.dns.successor())
        None =>
          (
            @init.Worker::new(launch(layout.spec(Dhcp))),
            @init.Worker::new(launch(layout.spec(Dns))),
          )
      }
      current = Some({ owner: pid, inbox, dhcp, dns, })
      pid
    },
    reaped: (pid, now) => {
      if current is Some(session) {
        session.reaped(pid, now)
      }
    },
    poll: now => {
      match current {
        Some(session) => session.poll(now)
        None => { fd: -1, timeout: -1, draining: false, }
      }
    },
    stop: now => if current is Some(session) { session.retire(now) },
  }
}
