///|
/// The caller owns the TTY and credential verifier. A request to check a
/// credential is not itself authorization; only a subsequent Accepted is.
pub(all) enum Action {
  Wait
  PasswordPrompt
  Check(Bytes, Bool)
  RetryPrompt
  Accepted
  Closed
}

///|
enum Stage {
  Username
  Password(Bool)
  Checking(Bool)
  Delay(Int64)
  Done
}

///|
pub struct Session {
  input : Input
  mut stage : Stage
}

///|
pub fn Session::new() -> Session {
  { input: Input::new(), stage: Username, }
}

///|
/// Inputs during a failed-attempt delay are discarded, including cancellation.
/// The caller must use a monotonic millisecond clock.
pub fn Session::feed(self : Session, byte : Byte) -> Action {
  match self.stage {
    Username =>
      match self.input.feed(byte) {
        Pending => Wait
        Cancelled => {
          self.stage = Done
          Closed
        }
        Invalid => {
          self.stage = Password(false)
          PasswordPrompt
        }
        Submitted(name) => {
          self.stage = Password(name == b"root")
          PasswordPrompt
        }
      }
    Password(name_ok) =>
      match self.input.feed(byte) {
        Pending => Wait
        Cancelled => {
          self.stage = Done
          Closed
        }
        Invalid => {
          self.stage = Checking(false)
          Check(b"", false)
        }
        Submitted(secret) => {
          self.stage = Checking(name_ok)
          Check(secret, name_ok)
        }
      }
    Checking(_) | Delay(_) | Done => Wait
  }
}

///|
/// Failed attempts always incur a delay before another prompt. Reject stale
/// verifier results and do not permit an invalid username to authenticate.
pub fn Session::verified(self : Session, valid : Bool, now : Int64) -> Action {
  guard self.stage is Checking(name_ok) else { return Wait }
  if valid && name_ok {
    self.stage = Done
    Accepted
  } else {
    self.stage = Delay(
      if now > 9223372036854773807L {
        9223372036854775807L
      } else {
        now + 2000L
      },
    )
    Wait
  }
}

///|
pub fn Session::tick(self : Session, now : Int64) -> Action {
  match self.stage {
    Delay(until) if now >= until => {
      self.stage = Username
      RetryPrompt
    }
    _ => Wait
  }
}
