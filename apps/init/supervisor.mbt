///|
const INITIAL_DELAY_MS = 2000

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
priv enum Action {
  Reboot
  Poweroff
  Retire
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
priv enum Service {
  Waiting(Int64, Int32) // start time, backoff in ms
  Running(Int32, Int64, Int32) // pid, started at, backoff in ms
  Stopping(Int32, Int64, Action) // pid, deadline, action after exit
  Shutdown(Action)
}

///|
fn Service::pid(self : Service) -> Int32 {
  match self {
    Running(pid, _, _) | Stopping(pid, _, _) => pid
    _ => 0
  }
}

///|
fn Service::timeout(self : Service, now : Int64) -> Int32 {
  match self {
    Waiting(at, _) | Stopping(_, at, _) => (at - now).max(0L).to_int()
    Running(_, _, _) => -1
    Shutdown(_) => 0
  }
}

///|
fn Service::next_timeout(
  self : Service,
  owner : Service,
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
fn retry(now : Int64, delay : Int32) -> Service {
  Waiting(now + delay.to_int64(), (delay * 2).min(8000))
}

///|
/// One unreaped PID identifies one instance. Only waitpid can move a running
/// service back to Waiting. A retry uses the original launch specification.
fn Service::start_due(
  self : Service,
  launch : Launch,
  now : Int64,
  owner~ : Bool,
  start~ : (Launch) -> Int32 = launch => launch.spawn(),
  worker? : String,
) -> Service {
  guard self is Waiting(at, delay) && now >= at else { return self }
  let pid = start(launch)
  guard pid > 1 else {
    let prefix = if owner { "owner " } else { "" }
    println("init: \{prefix}spawn failed errno=\{-pid}")
    return retry(now, delay)
  }
  let label = worker.unwrap_or(if owner { "owner" } else { "started" })
  println("init: \{label} pid=\{pid}")
  Running(pid, now, delay)
}

///|
fn Service::reaped(self : Service, pid : Int32, now : Int64) -> Service {
  // Reaping an adopted child must not affect the running service.
  guard self.pid() == pid else { return self }
  match self {
    Running(_, started, delay) =>
      retry(now, if now - started >= 10000L { INITIAL_DELAY_MS } else { delay })
    Stopping(_, _, action) => Shutdown(action)
    _ => self
  }
}

///|
fn Service::request(self : Service, action : Action, now : Int64) -> Service {
  match self {
    Running(pid, _, _) => Stopping(pid, now + 2000L, action)
    Waiting(_, _) => Shutdown(action)
    Stopping(_, _, _) | Shutdown(_) => self
  }
}

///|
fn Service::stop(self : Service, action : Action, now : Int64) -> Service {
  if self is Running(pid, _, _) {
    signal(pid, Terminate)
  }
  self.request(action, now)
}

///|
fn Service::escalate(self : Service, now : Int64) -> Service {
  guard self is Stopping(pid, deadline, action) && now >= deadline else {
    return self
  }
  signal(pid, Kill)
  Stopping(pid, now + 2000L, action)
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
