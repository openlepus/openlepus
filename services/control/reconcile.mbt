///|
/// One owner per resource. No copy of the desired configuration is retained.
/// A slow repair never creates a queue of older desired values.
struct Reconciler[T] {
  observe : async (T) -> @model.Condition
  repair : async (T) -> Unit
  clock_ms : () -> Int64
  interval_ms : Int32
  timeout_ms : Int32
  mut next_ms : Int64
  mut retry_ms : Int32
  mut awaiting_recovery : Bool
  mut running : Bool
  mut condition : @model.Condition
  mut repairs : UInt64
}

///|
/// Limit repeated attempts on a broken resource without blocking the owner
/// from accepting a new configuration or honoring a rollback deadline.
const MAX_RETRY_MS = 30000

///|
pub fn[T] Reconciler::Reconciler(
  observe~ : async (T) -> @model.Condition,
  repair~ : async (T) -> Unit,
  interval_ms~ : Int32 = 2000,
  timeout_ms~ : Int32 = 2000,
  clock_ms~ : () -> Int64 = @async.now,
) -> Reconciler[T] {
  let interval_ms = interval_ms.clamp(min=1, max=MAX_RETRY_MS)
  {
    observe,
    repair,
    clock_ms,
    interval_ms,
    timeout_ms: timeout_ms.max(1),
    next_ms: 0L,
    retry_ms: interval_ms,
    awaiting_recovery: false,
    running: false,
    condition: Unknown,
    repairs: 0UL,
  }
}

///|
/// Reconcile a current intent. Probe errors leave the resource untouched.
/// After a write, only a new observation can establish readiness.
///
/// ```mbt check
/// async test {
///   let live = Ref(0)
///   let c = @control.Reconciler(
///     observe=value => if live.val == value { Ready } else { Drifted },
///     repair=value => live.val = value,
///   )
///   assert_eq(c.check(42), Ready)
///   assert_eq(live.val, 42)
/// }
/// ```
pub async fn[T] Reconciler::check(
  self : Reconciler[T],
  desired : T,
) -> @model.Condition {
  self.poll(desired).unwrap_or(self.condition)
}

///|
/// Return a result only when a new observation completed. A caller that
/// publishes timestamps must leave a cached result's timestamp unchanged.
///
/// ```mbt check
/// async test {
///   let c = @control.Reconciler(observe=(_ : Unit) => Ready, repair=_ => (), clock_ms=() => {
///     0L
///   })
///   assert_eq(c.poll(()), Some(Ready))
///   assert_eq(c.poll(()), None)
/// }
/// ```
pub async fn[T] Reconciler::poll(
  self : Reconciler[T],
  desired : T,
  record~ : (@model.EventKind) -> Unit = _ => (),
) -> @model.Condition? {
  // The scheduler uses wall time. A clock correction on boot must not
  // postpone a probe for longer than the largest possible retry delay.
  let remaining = self.next_ms - (self.clock_ms)()
  if self.running || (remaining > 0L && remaining <= MAX_RETRY_MS.to_int64()) {
    return None
  }
  self.running = true
  defer {
    self.running = false
  }
  let mut attempted = false
  let result = @async.with_timeout(self.timeout_ms, () => {
    let current = (self.observe)(desired)
    guard current == Drifted else { return current }
    record(Missing)
    attempted = true
    record(Repairing)
    (self.repair)(desired)
    (self.observe)(desired)
  }) catch {
    err if @async.is_being_cancelled() => raise err
    _ => Unknown
  }
  self.condition = result
  if attempted {
    // A returned write is not recovery evidence. Only the independent
    // readback can report the resource ready.
    record(
      match result {
        Ready => Recovered
        Drifted => Failed
        Disabled | TimedOut | Unknown => Unknown
      },
    )
  }
  // A supervised worker can return after the immediate readback failed.
  // Close the incident once without crediting that write as a verified repair.
  if !attempted && self.awaiting_recovery && result == Ready {
    record(Recovered)
  }
  self.awaiting_recovery = (attempted || self.awaiting_recovery) &&
    !(result is (Ready | Disabled))
  let delay = if result is (Ready | Disabled) {
    if attempted && result == Ready {
      self.repairs += 1UL
    }
    self.retry_ms = self.interval_ms
    self.interval_ms
  } else {
    let retry = self.retry_ms
    self.retry_ms = retry.min(MAX_RETRY_MS / 2) * 2
    retry
  }
  self.next_ms = (self.clock_ms)() + delay.to_int64()
  Some(result)
}

///|
/// Count only repairs that passed their readback. This also makes a fast
/// recovery visible when both adjacent snapshots report Ready.
pub fn[T] Reconciler::repairs(self : Reconciler[T]) -> UInt64 {
  self.repairs
}

///|
/// The owner calls this after replacing the intent, serialized with check.
pub fn[T] Reconciler::invalidate(self : Reconciler[T]) -> Unit {
  self.awaiting_recovery = false
  self.next_ms = 0L
  self.retry_ms = self.interval_ms
  self.condition = Unknown
}
