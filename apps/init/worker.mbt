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
  mut child : Service
}

///|
pub fn Worker::new(launch : Launch) -> Worker {
  { launch, generation: 0L, enabled: Some(false), child: Shutdown(Retire), }
}

///|
pub fn Worker::select(
  self : Worker,
  generation : Int64,
  enabled : Bool,
  now : Int64,
) -> Bool {
  guard self.enabled is Some(_) &&
    self.launch.role is Some(_) &&
    generation > self.generation else {
    return false
  }
  self.generation = generation
  self.enabled = Some(enabled)
  self.child = self.child.stop(Retire, now)
  true
}

///|
/// Invalidate the whole controller session, including deferred retries.
pub fn Worker::retire(self : Worker, now : Int64) -> Unit {
  self.enabled = None
  self.child = self.child.stop(Retire, now)
}

///|
pub fn Worker::reaped(self : Worker, pid : Int32, now : Int64) -> Unit {
  self.child = self.child.reaped(pid, now)
}

///|
pub fn Worker::pid(self : Worker) -> Int32 {
  self.child.pid()
}

///|
pub fn Worker::poll(self : Worker, now : Int64, ready~ : Bool) -> Int32 {
  self.child = self.child.escalate(now)
  if ready && self.enabled == Some(true) && self.launch.role is Some(name) {
    if self.child is Shutdown(Retire) {
      self.child = Waiting(now, INITIAL_DELAY_MS)
    }
    if self.child is Waiting(at, _) && now >= at {
      let label = "worker role=\{name} subnet=lan generation=\{self.generation}"
      self.child = self.child.start_due(
        self.launch,
        now,
        owner=false,
        worker=label,
      )
    }
  }
  if self.child is Shutdown(_) {
    -1
  } else {
    self.child.timeout(now)
  }
}
