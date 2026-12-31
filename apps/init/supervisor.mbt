///|
using @service {type Child, type ExitAction}

///|
/// Manager blocks further writes before it hands a restart, reset or
/// install receipt to httpd. Allow one short interval for that handoff
/// without requiring an acknowledgement from either process or the client.
priv struct RestartWindow {
  mut due : Int64?
}

///|
fn RestartWindow::ready(
  self : RestartWindow,
  now : Int64,
  requested~ : Bool,
  expired~ : Bool,
) -> Bool {
  if expired {
    return true
  }
  if self.due is Some(at) {
    return now >= at
  }
  if requested {
    self.due = Some(now + 250L)
  }
  false
}

///|
fn RestartWindow::wait(
  self : RestartWindow,
  delay : Int32,
  now : Int64,
  trial~ : Bool,
) -> Int32 {
  let mut wait = if delay < 0 { 1000 } else { delay.min(1000) }
  if self.due is Some(at) {
    wait = wait.min((at - now).max(0L).to_int())
  }
  // If supervision crossed the deadline, check expiry without sleeping.
  if trial {
    let end = @model.SYSTEM_TRIAL_SECONDS.to_int64() * 1000L
    wait = wait.min((end - now).max(0L).to_int())
  }
  wait
}

///|
/// The trusted boot profile supplies these immutable launch parameters.
/// A role is one explicit argument. It never grants additional privileges.
pub(all) struct Launch {
  executable : String
  role : String?
  no_new_privs : Bool
}

///|
fn Launch::single(executable : String, no_new_privs~ : Bool = false) -> Launch {
  { executable, role: None, no_new_privs, }
}

///|
pub fn Launch::spawn(self : Launch, sender~ : Int32 = -1) -> Int32 {
  let role = self.role.unwrap_or("")
  guard self.executable.has_prefix("/") &&
    !self.executable.contains("\u0000") &&
    self.role != Some("") &&
    !role.contains("\u0000") else { // EINVAL
    return -22
  }
  spawn(
    @utf8.encode(self.executable + "\u0000"),
    @utf8.encode(role + "\u0000"),
    self.no_new_privs,
    sender,
  )
}

///|
fn Child::timeout(self : Child, now : Int64) -> Int32 {
  match self {
    Waiting(at, _) | Stopping(_, at, _) => (at - now).max(0L).to_int()
    Running(_, _, _) => -1
    Shutdown(_) => 0
  }
}

///|
fn Child::next_timeout(
  self : Child,
  owner : Child,
  router : Bool,
  now : Int64,
) -> Int32 {
  let wait = self.timeout(now)
  if self is Shutdown(_) && owner is Stopping(_, _, _) {
    return owner.timeout(now)
  }
  guard router &&
    (self is (Running(_, _, _) | Waiting(_, _)) || owner is Stopping(_, _, _)) else {
    return wait
  }
  let next = owner.timeout(now)
  if wait < 0 || (next >= 0 && next < wait) {
    next
  } else {
    wait
  }
}

///|
/// One unreaped PID identifies one instance. Only waitpid can move a running
/// service back to Waiting. A retry uses the original launch specification.
fn Child::start_due(
  self : Child,
  launch : Launch,
  now : Int64,
  owner~ : Bool,
  start~ : (Launch) -> Int32 = launch => launch.spawn(),
  worker? : String,
) -> Child {
  guard self.due(now) else { return self }
  let pid = start(launch)
  if pid <= 1 {
    let prefix = if owner { "owner " } else { "" }
    println("init: \{prefix}spawn failed errno=\{-pid}")
  } else {
    let label = worker.unwrap_or(if owner { "owner" } else { "started" })
    println("init: \{label} pid=\{pid}")
  }
  self.spawned(pid, now)
}

///|
fn Child::stop(self : Child, action : ExitAction, now : Int64) -> Child {
  if self is Running(pid, _, _) {
    signal(pid, Terminate)
  }
  self.request(action, now)
}

///|
fn Child::escalate(self : Child, now : Int64) -> Child {
  guard self is Stopping(pid, deadline, _) && now >= deadline else {
    return self
  }
  signal(pid, Kill)
  self.after_kill(now)
}

///|
// waitpid without WUNTRACED reports exits and signal deaths.
// Drop the core-dump bit when converting a signal to shell status.
fn exit_status(raw : Int32) -> Int32 {
  let signal = raw & 0x7f
  if signal == 0 {
    (raw >> 8) & 0xff
  } else {
    128 + signal
  }
}

///|
/// Retire is internal to a supervised replacement. Only a matching waitpid
/// releases the old slot. Power requests received during retirement win.
fn supervised_reaped(
  child : Child,
  pid : Int32,
  now : Int64,
  shutdown : ExitAction?,
) -> Child {
  match child.reaped(pid, now) {
    Shutdown(Retire) =>
      match shutdown {
        Some(action) => Shutdown(action)
        None => Child::initial(now)
      }
    other => other
  }
}

///|
/// One owner for unreaped children and their restart deadlines. PID 1 supplies
/// waitpid events, monotonic time and power requests. Boot and watchdog policy
/// stay in the outer loop.
priv struct Supervisor {
  program : Launch
  network : Launch?
  workers : Workers?
  mut service : Child
  mut owner : Child
  mut rescue : Child
  mut shutdown : ExitAction?
}

///|
fn Supervisor::new(
  program : Launch,
  network : Launch?,
  workers : Workers?,
  native_shell~ : Bool,
) -> Supervisor {
  {
    program,
    network,
    workers,
    service: Child::initial(0L),
    owner: Child::initial(0L),
    rescue: if native_shell {
      Child::initial(0L)
    } else {
      Shutdown(Retire)
    },
    shutdown: None,
  }
}

///|
fn Supervisor::reaped(self : Supervisor, pid : Int32, now : Int64) -> Unit {
  self.owner = supervised_reaped(self.owner, pid, now, self.shutdown)
  self.service = supervised_reaped(self.service, pid, now, self.shutdown)
  self.rescue = self.rescue.reaped(pid, now)
  if self.workers is Some(children) {
    (children.reaped)(pid, now)
  }
}

///|
fn Supervisor::control(
  self : Supervisor,
  endpoint : SupervisorControl,
  now : Int64,
  allowed~ : () -> Bool,
) -> Unit {
  let (service, owner) = endpoint.poll(self.service, self.owner, now, allowed~)
  if self.service is Running(pid, _, _) && service is Stopping(_, _, Retire) {
    signal(pid, Terminate)
  }
  if self.owner is Running(pid, _, _) && owner is Stopping(_, _, Retire) {
    signal(pid, Terminate)
  }
  self.owner = owner
  self.service = service
}

///|
fn Supervisor::poll(self : Supervisor, now : Int64) -> Watch {
  let mut watch = match self.workers {
    Some(children) => (children.poll)(now)
    None => Watch::{ fd: -1, timeout: -1, draining: false, }
  }
  // A stopped process is still the sole writer until reaped.
  if self.network is Some(launch) &&
    self.owner.due(now) &&
    !watch.draining &&
    self.service is (Running(_, _, _) | Waiting(_, _)) {
    let start = match self.workers {
      Some(children) => children.start
      None => launch => launch.spawn()
    }
    self.owner = self.owner.start_due(launch, now, owner=true, start~)
    // Include the newly created inbox in this same wait.
    if self.workers is Some(children) && self.owner is Running(_, _, _) {
      watch = (children.poll)(now)
    }
  }
  self.owner = self.owner.escalate(now)
  self.service = self.service.escalate(now)
  self.rescue = self.rescue.escalate(now)
  if self.service is (Running(_, _, _) | Waiting(_, _)) &&
    self.rescue is Waiting(_, _) {
    self.rescue = self.rescue.start_due(
      Launch::single("/bin/lsh"),
      now,
      owner=false,
      worker="serial rescue",
    )
  }
  self.service = self.service.start_due(self.program, now, owner=false)
  watch
}

///|
fn Supervisor::finished(self : Supervisor, watch : Watch) -> ExitAction? {
  guard self.service is Shutdown(action) else { return None }
  if self.owner is Stopping(_, _, _) ||
    self.rescue is Stopping(_, _, _) ||
    watch.draining {
    None
  } else {
    Some(action)
  }
}

///|
fn Supervisor::timeout(self : Supervisor, watch : Watch, now : Int64) -> Int32 {
  let mut delay = self.service.next_timeout(
    self.owner,
    self.network is Some(_) && !watch.draining,
    now,
  )
  if watch.draining && self.service is Shutdown(_) && self.owner is Shutdown(_) {
    delay = watch.timeout
  } else if watch.timeout >= 0 && (delay < 0 || watch.timeout < delay) {
    delay = watch.timeout
  }
  if self.rescue is (Waiting(_, _) | Stopping(_, _, _)) {
    let rescue_delay = self.rescue.timeout(now)
    if delay < 0 || (self.service is Shutdown(_) && delay == 0) {
      delay = rescue_delay
    } else {
      delay = delay.min(rescue_delay)
    }
  }
  delay
}

///|
fn Supervisor::stop(
  self : Supervisor,
  action : ExitAction,
  now : Int64,
) -> Unit {
  guard self.shutdown is None else { return }
  self.shutdown = Some(action)
  self.service = self.service.stop(action, now)
  self.rescue = self.rescue.stop(action, now)
  if self.program.role is Some(_) {
    self.owner = self.owner.stop(action, now)
  }
  if self.workers is Some(children) {
    (children.stop)(now)
  }
}
