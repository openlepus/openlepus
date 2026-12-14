///|
/// One service owner serializes transitions. Share immutable values, never
/// credentials or mutable configuration, with readers of the snapshot.
struct Runtime[C, S] {
  accepts : (C) -> Bool
  mut confirmed : C
  mut trial : C?
  mut current : Snapshot[S]
}

///|
#derive(Eq, Debug)
pub(all) enum Event {
  Stopped
  Started
  Applied
  Confirmed
  RolledBack
  Published
  Failed
  Recovered
}

///|
/// Counts completed observations across runs, independent of reader count.
#derive(Eq, Debug)
pub(all) struct Metrics {
  published : UInt64
  failures : UInt64
}

///|
#derive(Eq, Debug)
pub(all) struct Snapshot[S] {
  epoch : UInt64
  revision : UInt64
  event : Event
  running : Bool
  failed : Bool
  trial : Bool
  value : S?
  metrics : Metrics
}

///|
pub fn[C, S] Runtime::new(config : C, accepts~ : (C) -> Bool) -> Runtime[C, S]? {
  guard accepts(config) else { return None }
  Some({
    accepts,
    confirmed: config,
    trial: None,
    current: {
      epoch: 0UL,
      revision: 0UL,
      event: Stopped,
      running: false,
      failed: false,
      trial: false,
      value: None,
      metrics: { published: 0UL, failures: 0UL, },
    },
  })
}

///|
pub fn[C, S] Runtime::config(self : Runtime[C, S]) -> C {
  self.trial.unwrap_or(self.confirmed)
}

///|
pub fn[C, S] Runtime::snapshot(self : Runtime[C, S]) -> Snapshot[S] {
  self.current
}

///|
/// Latest-only delivery. A revision gap means replace the entire local view.
pub fn[C, S] Runtime::since(
  self : Runtime[C, S],
  revision : UInt64,
) -> Snapshot[S]? {
  if revision == self.current.revision {
    None
  } else {
    Some(self.current)
  }
}

///|
fn[C, S] Runtime::transition(self : Runtime[C, S], event : Event) -> Unit {
  let old = self.current
  let reset = event != Confirmed
  self.current = {
    ..old,
    event,
    running: event != Stopped,
    failed: !reset && old.failed,
    trial: self.trial is Some(_),
    revision: old.revision + 1UL,
    epoch: if reset {
      old.epoch + 1UL
    } else {
      old.epoch
    },
    value: if reset {
      None
    } else {
      old.value
    },
  }
}

///|
pub fn[C, S] Runtime::start(self : Runtime[C, S]) -> Unit {
  if !self.current.running {
    self.transition(Started)
  }
}

///|
pub fn[C, S] Runtime::stop(self : Runtime[C, S]) -> Unit {
  if self.current.running {
    self.trial = None
    self.transition(Stopped)
  }
}

///|
/// Return a token for this trial only. The owner controls deadlines and I/O.
pub fn[C, S] Runtime::apply(self : Runtime[C, S], config : C) -> UInt64? {
  guard self.current.running && self.trial is None && (self.accepts)(config) else {
    return None
  }
  self.trial = Some(config)
  self.transition(Applied)
  Some(self.current.epoch)
}

///|
pub fn[C, S] Runtime::confirm(self : Runtime[C, S], epoch : UInt64) -> Bool {
  guard self.trial is Some(next) && self.current.epoch == epoch else {
    return false
  }
  self.confirmed = next
  self.trial = None
  self.transition(Confirmed)
  true
}

///|
pub fn[C, S] Runtime::rollback(self : Runtime[C, S], epoch : UInt64) -> Bool {
  guard self.trial is Some(_) && self.current.epoch == epoch else {
    return false
  }
  self.trial = None
  self.transition(RolledBack)
  true
}

///|
/// Capture the epoch before asynchronous work. None records a failed attempt.
/// Ignore work from a stopped or reconfigured instance without counting it.
pub fn[C, S] Runtime::publish(
  self : Runtime[C, S],
  epoch : UInt64,
  value : S?,
) -> Bool {
  let old = self.current
  guard old.running && epoch == old.epoch else { return false }
  let counts = old.metrics
  let (event, metrics) = match value {
    None => (Failed, { ..counts, failures: counts.failures + 1UL, })
    Some(_) =>
      (
        if old.failed {
          Recovered
        } else {
          Published
        },
        { ..counts, published: counts.published + 1UL, },
      )
  }
  self.current = {
    ..old,
    value,
    event,
    metrics,
    failed: value is None,
    revision: old.revision + 1UL,
  }
  true
}
