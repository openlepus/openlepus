///|
/// A trial keeps the last durable intent. Its owner performs I/O serially and
/// switches back to Confirmed only after a successful save or restoration.
pub(all) enum Trial[T] {
  Confirmed(T)
  Pending(T, T, Int32, String) // candidate, saved, deadline, trial ID
}

///|
#derive(Eq, Debug)
pub(all) enum Decision[T] {
  Keep
  Persist(T)
  Restore(T)
}

///|
/// The public status protocol represents a confirmed value with deadline zero.
pub fn[T] Trial::status(self : Trial[T]) -> (T, Int32) {
  match self {
    Confirmed(value) => (value, 0)
    Pending(value, _, deadline, _) => (value, deadline)
  }
}

///|
pub fn[T] Trial::id(self : Trial[T]) -> String? {
  match self {
    Confirmed(_) => None
    Pending(_, _, _, trial_id) => Some(trial_id)
  }
}

///|
/// Time is measured in seconds since boot. Expiration takes precedence over
/// a confirmation, including a check that finished exactly at the deadline.
///
/// ```mbt check
/// test {
///   let stable : @service.Trial[Int32] = Confirmed(1)
///   let trial = stable.begin(2, deadline=30, trial_id="one")
///   assert_eq(trial.decide(29, confirmed=true), Persist(2))
///   assert_eq(trial.decide(30, confirmed=true), Restore(1))
/// }
/// ```
pub fn[T] Trial::decide(
  self : Trial[T],
  now : Int32,
  confirmed~ : Bool,
) -> Decision[T] where {
  proof_ensure: result => decided(self, now, confirmed, result),
} {
  match self {
    Pending(_, saved, deadline, _) if now >= deadline => Restore(saved)
    Pending(value, _, _, _) if confirmed => Persist(value)
    _ => Keep
  }
}

///|
/// Start or settle only after the adapter has selected the recovery record,
/// applied a rollback, or completed the final synchronization.
pub fn[T] Trial::settled(
  value : T,
) -> Trial[T] where {
  proof_ensure: next => same_payload(next, Confirmed(value)),
  proof_ensure: next => anchored(next, value),
} {
  Confirmed(value)
}

///|
pub fn[T] Trial::can_begin(
  self : Trial[T],
  writable~ : Bool,
) -> Bool where {
  proof_ensure: ok => ok == admitted(self, writable),
} {
  match self {
    Confirmed(_) => writable
    Pending(_, _, _, _) => false
  }
}

///|
/// The controller admits a new trial only from Confirmed. Specify the
/// effective value captured even for a nested call, without assuming that gate.
pub fn[T] Trial::begin(
  self : Trial[T],
  next : T,
  deadline~ : Int32,
  trial_id~ : String,
) -> Trial[T] where {
  proof_ensure: trial => opened(self, trial, next, deadline, trial_id),
} {
  let saved = match self {
    Confirmed(value) | Pending(value, _, _, _) => value
  }
  Pending(next, saved, deadline, trial_id)
}

///|
pub fn[T] Trial::saved(
  self : Trial[T],
) -> T where {
  proof_ensure: value => anchored(self, value),
} {
  match self {
    Confirmed(value) => value
    Pending(_, saved, _, _) => saved
  }
}

///|
/// A retry cannot solicit another confirmation after replacing the primary.
#derive(Eq, Debug)
pub(all) enum TrialWork {
  Wait
  Rollback
  Synchronize
  Check
}

///|
pub fn[T] Trial::work(
  self : Trial[T],
  remaining_ms : Int64,
  restoring~ : Bool,
  replaced~ : Bool,
) -> TrialWork where {
  proof_ensure: action => {
    scheduled(self, remaining_ms, restoring, replaced, action)
  },
  proof_ensure: action => !replaced || !same_payload(action, Check),
} {
  if remaining_ms > 0L && remaining_ms <= 30000L {
    Wait
  } else if restoring {
    Rollback
  } else {
    match self {
      Confirmed(_) => Wait
      Pending(_, _, _, _) => if replaced { Synchronize } else { Check }
    }
  }
}

///|
/// Only the surviving names matter. An interrupted save may have left
/// a readable new primary, but its backup still takes precedence.
#derive(Eq, Debug)
pub(all) enum RecoveryRecord {
  Missing
  Primary
  Previous
}

///|
pub fn recovery_record(
  previous~ : Bool,
  primary~ : Bool,
) -> RecoveryRecord where {
  proof_ensure: record => {
    match record {
      Previous => previous
      Primary => !previous && primary
      Missing => !previous && !primary
    }
  },
} {
  if previous {
    Previous
  } else if primary {
    Primary
  } else {
    Missing
  }
}

///|
/// Report only the effect performed by the serialized trial owner. A
/// rename awaiting directory sync is still incomplete. A successful live
/// restoration may leave separate disk repair work in the adapter.
pub(all) enum TrialEffect {
  Saved
  Restored
  Incomplete
}

///|
/// Use the values captured at admission. A failed effect preserves the
/// trial identity, deadline and recovery value for the owner's next pass.
pub fn[T] Trial::complete(
  self : Trial[T],
  effect : TrialEffect,
) -> Trial[T] where {
  proof_ensure: next => trial_effect(self, effect, next),
} {
  match self {
    Confirmed(_) => self
    Pending(candidate, saved, _, _) =>
      match effect {
        Saved => Confirmed(candidate)
        Restored => Confirmed(saved)
        Incomplete => self
      }
  }
}
