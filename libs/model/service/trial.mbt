///|
/// A trial keeps the last durable intent. Its owner performs I/O serially and
/// switches back to Confirmed only after a successful save or restoration.
pub(all) enum Trial[T] {
  Confirmed(T)
  Pending(T, saved~ : T, deadline~ : Int32, trial_id~ : String)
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
    Pending(value, deadline~, ..) => (value, deadline)
  }
}

///|
pub fn[T] Trial::id(self : Trial[T]) -> String? {
  match self {
    Confirmed(_) => None
    Pending(_, trial_id~, ..) => Some(trial_id)
  }
}

///|
/// Time is measured in seconds since boot. Expiration takes precedence over
/// a confirmation, including a check that finished exactly at the deadline.
///
/// ```mbt check
/// test {
///   let trial : @service.Trial[Int32] = Pending(
///     2,
///     saved=1,
///     deadline=30,
///     trial_id="one",
///   )
///   assert_eq(trial.decide(29, confirmed=true), Persist(2))
///   assert_eq(trial.decide(30, confirmed=true), Restore(1))
/// }
/// ```
pub fn[T] Trial::decide(
  self : Trial[T],
  now : Int32,
  confirmed~ : Bool,
) -> Decision[T] where {
  proof_ensure: result => {
    match self {
      Confirmed(_) =>
        match result {
          Keep => true
          _ => false
        }
      Pending(candidate, saved~, deadline~, ..) =>
        match result {
          Restore(value) => now >= deadline && same_payload(value, saved)
          Persist(value) =>
            now < deadline && confirmed && same_payload(value, candidate)
          Keep => now < deadline && !confirmed
        }
    }
  },
} {
  match self {
    Pending(_, saved~, deadline~, ..) if now >= deadline => Restore(saved)
    Pending(value, ..) if confirmed => Persist(value)
    _ => Keep
  }
}
