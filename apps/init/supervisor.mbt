///|
const INITIAL_DELAY_MS = 2000

///|
priv enum Action {
  Reboot
  Poweroff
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
  guard router && self is (Running(_, _, _) | Waiting(_, _)) else {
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
