///|
/// One supervisor slot. Time and retry delays are monotonic milliseconds.
/// Only a matching waitpid result releases a live PID.
pub(all) enum Child {
  Waiting(Int64, Int64)
  Running(Int32, Int64, Int64)
  Stopping(Int32, Int64, ExitAction)
  Shutdown(ExitAction)
}

///|
pub(all) enum ExitAction {
  Reboot
  Poweroff
  Retire
}

///|
pub fn Child::initial(
  now : Int64,
) -> Child where {
  proof_require: clock_ms(now),
  proof_ensure: next => same_payload(next, Waiting(now, 2000L)),
  proof_ensure: next => sound(next),
} {
  Waiting(now, 2000L)
}

///|
pub fn Child::pid(
  self : Child,
) -> Int32 where {
  proof_ensure: pid => pid == owned(self),
} {
  match self {
    Running(pid, _, _) | Stopping(pid, _, _) => pid
    _ => 0
  }
}

///|
pub fn Child::due(
  self : Child,
  now : Int64,
) -> Bool where {
  proof_ensure: due => due == launchable(self, now),
  proof_ensure: due => !due || owned(self) == 0,
} {
  match self {
    Waiting(start, _) => now >= start
    _ => false
  }
}

///|
fn retry(
  now : Int64,
  delay : Int64,
) -> Child where {
  proof_require: clock_ms(now),
  proof_require: bounded_retry(delay),
  proof_ensure: next => retried(next, now, delay),
  proof_ensure: next => sound(next),
} {
  Waiting(now + delay, if delay >= 4000L { 8000L } else { delay * 2L })
}

///|
/// The adapter calls spawn synchronously, only after due returns true.
pub fn Child::spawned(
  self : Child,
  pid : Int32,
  now : Int64,
) -> Child where {
  proof_require: clock_ms(now),
  proof_require: sound(self),
  proof_ensure: next => sound(next),
  proof_ensure: next => started(self, next, pid, now),
  proof_ensure: next => retained(self, next),
  proof_ensure: next => owned(self) == 0 || same_payload(next, self),
} {
  match self {
    Waiting(start, delay) if now >= start =>
      if pid > 1 {
        Running(pid, now, delay)
      } else {
        retry(now, delay)
      }
    _ => self
  }
}

///|
pub fn Child::reaped(
  self : Child,
  pid : Int32,
  now : Int64,
) -> Child where {
  proof_require: clock_ms(now),
  proof_require: sound(self),
  proof_ensure: next => sound(next),
  proof_ensure: next => reaped_child(self, next, pid, now),
  proof_ensure: next => owned(self) == pid || retained(self, next),
  proof_ensure: next => owned(self) == pid || same_payload(next, self),
  proof_ensure: next => owned(self) != pid || owned(next) == 0,
} {
  match self {
    Running(child, since, delay) if child == pid =>
      retry(now, if now - since >= 10000L { 2000L } else { delay })
    Stopping(child, _, action) if child == pid => Shutdown(action)
    _ => self
  }
}

///|
pub fn Child::request(
  self : Child,
  action : ExitAction,
  now : Int64,
) -> Child where {
  proof_require: clock_ms(now),
  proof_require: sound(self),
  proof_ensure: next => sound(next),
  proof_ensure: next => owned(next) == owned(self),
  proof_ensure: next => stopping(self, next, action, now),
  proof_ensure: next => retained(self, next),
} {
  match self {
    Running(pid, _, _) => Stopping(pid, now + 2000L, action)
    Waiting(_, _) => Shutdown(action)
    Stopping(_, _, _) | Shutdown(_) => self
  }
}

///|
pub fn Child::after_kill(
  self : Child,
  now : Int64,
) -> Child where {
  proof_require: clock_ms(now),
  proof_require: sound(self),
  proof_ensure: next => sound(next),
  proof_ensure: next => owned(next) == owned(self),
  proof_ensure: next => escalated(self, next, now),
  proof_ensure: next => retained(self, next),
} {
  match self {
    Stopping(pid, deadline, action) if now >= deadline =>
      Stopping(pid, now + 2000L, action)
    _ => self
  }
}
