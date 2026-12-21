///|
/// A trailing field section may be followed by End in the same codec turn.
/// Refusal takes precedence even when a cancelled pump is ready to run.
#derive(Eq, Debug)
pub(all) enum Input {
  Receiving
  Ended
  Refused
}

///|
pub fn Input::finish(
  self : Input,
  reject~ : Bool,
) -> Input where {
  proof_ensure: result => finished(self, reject, result),
} {
  match self {
    Refused => Refused
    Receiving | Ended => if reject { Refused } else { Ended }
  }
}

///|
#derive(Eq, Debug)
pub(all) enum Transfer {
  Abort
  Wait
  Send(Int32)
  Complete
}

///|
/// The Manager treats receipt of the advertised length as EOF. Keep at
/// least one byte back until END_STREAM. Small operations can take effect
/// without reading their body, so wait before submitting the call itself.
pub fn Input::transfer(
  self : Input,
  declared : Int32,
  received : Int32,
  pending : Int32,
  upload~ : Bool,
) -> Transfer where {
  proof_ensure: result => {
    !same_state(self, Refused) || same_state(result, Abort)
  },
  proof_ensure: result => {
    match result {
      Abort =>
        same_state(self, Refused) ||
        pending < 0 ||
        pending > received ||
        received > declared ||
        (same_state(self, Ended) && received != declared)
      Wait =>
        same_state(self, Receiving) &&
        pending >= 0 &&
        pending <= received &&
        received <= declared &&
        (!upload || pending == 0 || (received == declared && pending == 1))
      Send(n) =>
        n > 0 &&
        n <= pending &&
        pending <= received &&
        received <= declared &&
        (
          (same_state(self, Ended) && received == declared && n == pending) ||
          (
            same_state(self, Receiving) &&
            upload &&
            received - pending + n < declared &&
            (if received < declared { n == pending } else { n == pending - 1 })
          )
        )
      Complete =>
        same_state(self, Ended) &&
        received == declared &&
        pending == 0 &&
        declared >= 0
    }
  },
} {
  if pending < 0 || pending > received || received > declared {
    Abort
  } else {
    match self {
      Refused => Abort
      Ended =>
        if received != declared {
          Abort
        } else if pending == 0 {
          Complete
        } else {
          Send(pending)
        }
      Receiving =>
        if !upload || pending == 0 {
          Wait
        } else if received < declared {
          Send(pending)
        } else if pending == 1 {
          Wait
        } else {
          Send(pending - 1)
        }
    }
  }
}
