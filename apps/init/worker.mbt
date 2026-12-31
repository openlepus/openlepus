///|
/// Optional child supervision for a direct boot profile. The common init
/// loop owns waitpid, signals and the wait deadline. The profile owns its
/// launch plans, controller channel and mapping from intent to workers.
pub(all) struct Workers {
  start : (Launch) -> Int32
  reaped : (Int32, Int64) -> Unit
  poll : (Int64) -> Watch
  stop : (Int64) -> Unit
}

///|
pub(all) struct Watch {
  fd : Int32
  timeout : Int32
  draining : Bool
}

///|
/// One foreground child for one role and subnet. Keep the latest desired
/// generation separate from the unreaped PID of the previous generation.
struct Worker {
  launch : Launch
  mut generation : Int64
  mut enabled : Bool? // None after the owner exits or PID 1 starts shutdown.
  mut child : Child
  mut hold_until : Int64?
}

///|
pub fn Worker::new(launch : Launch) -> Worker {
  {
    launch,
    generation: 0L,
    enabled: Some(false),
    child: Shutdown(Retire),
    hold_until: None,
  }
}

///|
/// Only a live child can bridge a session gap. A failed replacement cannot buy more time.
pub fn Worker::disconnect(self : Worker, now : Int64) -> Unit {
  if self.child is Running(_, _, _) &&
    (self.enabled == Some(true) || self.hold_until is Some(_)) {
    self.enabled = None
    if self.hold_until is None {
      // Allow the longest controller backoff (8 s) plus startup.
      self.hold_until = Some(now + 10000L)
    }
  } else {
    self.retire(now)
  }
}

///|
/// A fresh inbox starts a new generation space. Move waitpid responsibility
/// out of the retired record so late calls cannot signal the transferred PID.
pub fn Worker::successor(self : Worker) -> Worker {
  let next = Worker::new(self.launch)
  if self.enabled is None && self.hold_until is Some(_) {
    next.child = self.child
    next.hold_until = self.hold_until
    self.child = Shutdown(Retire)
    self.hold_until = None
  }
  next
}

///|
pub fn Worker::draining(self : Worker) -> Bool {
  self.pid() > 1 && self.hold_until is None
}

///|
pub fn Worker::select(
  self : Worker,
  generation : Int64,
  enabled : Bool,
  now : Int64,
  matching~ : Bool = true,
) -> Bool {
  guard self.enabled is Some(_) &&
    self.launch.role is Some(_) &&
    generation > self.generation else {
    return false
  }
  self.generation = generation
  self.enabled = Some(enabled)
  if self.hold_until is Some(deadline) &&
    now < deadline &&
    matching &&
    generation == 1L &&
    enabled {
    // Commit only when the entire batch has drained on a live channel.
    return true
  }
  self.hold_until = None
  self.child = self.child.stop(Retire, now)
  true
}

///|
/// Invalidate the whole controller session, including deferred retries.
pub fn Worker::retire(self : Worker, now : Int64) -> Unit {
  self.enabled = None
  self.hold_until = None
  self.child = self.child.stop(Retire, now)
}

///|
pub fn Worker::reaped(self : Worker, pid : Int32, now : Int64) -> Unit {
  self.child = self.child.reaped(pid, now)
  if self.hold_until is Some(_) && self.child is Waiting(_, _) {
    self.hold_until = None
    if self.enabled != Some(true) {
      self.child = Shutdown(Retire)
    }
  }
}

///|
/// Keep the failed launch owned until waitpid, including the normal
/// failure backoff. Retire would treat a failed handshake as a planned exit.
pub fn Worker::failed_start(self : Worker) -> Unit {
  if self.child is Running(pid, _, _) {
    signal(pid, Kill)
  }
}

///|
pub fn Worker::running(self : Worker) -> Bool {
  self.child is Running(_, _, _)
}

///|
pub fn Worker::pid(self : Worker) -> Int32 {
  self.child.pid()
}

///|
pub fn Worker::poll(
  self : Worker,
  now : Int64,
  ready~ : Bool,
  start~ : (Launch) -> Int32 = launch => launch.spawn(),
) -> Int32 {
  if self.hold_until is Some(deadline) {
    if now >= deadline {
      self.child = self.child.stop(Retire, now)
    } else if !ready || self.enabled != Some(true) {
      return (deadline - now).to_int()
    }
    self.hold_until = None
  }
  self.child = self.child.escalate(now)
  if ready && self.enabled == Some(true) && self.launch.role is Some(name) {
    if self.child is Shutdown(Retire) {
      self.child = Child::initial(now)
    }
    if self.child.due(now) {
      let label = "worker role=\{name} subnet=lan generation=\{self.generation}"
      self.child = self.child.start_due(
        self.launch,
        now,
        owner=false,
        worker=label,
        start~,
      )
    }
  }
  if self.child is Shutdown(_) {
    -1
  } else {
    self.child.timeout(now)
  }
}
