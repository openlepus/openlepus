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
