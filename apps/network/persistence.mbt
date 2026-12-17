///|
/// The active trial and its durable outcome belong to one serialized owner.
/// A retry performs at most one pass per tick, without sleeping in the
/// controller or replaying an accepted command.
priv struct Persistence[T] {
  store : Store[T]
  mut trial : @service.Trial[T]
  mut state : @model.StorageState
  mut setup : Bool
  mut disk : DiskRepair
  mut retry_at : Int64
  mut delay : Int64
  record : (@model.EventKind, String?) -> Unit
  mut activation : String?
  mut confirmation : String?
}

///|
priv enum DiskRepair {
  Idle
  Inspect
  Rewrite
}

///|
fn[T] Persistence::new(
  store : Store[T],
  initial : T,
  interrupted : Bool,
  setup~ : Bool = false,
  record~ : (@model.EventKind, String?) -> Unit = (_, _) => (),
) -> Persistence[T] {
  {
    store,
    setup,
    trial: Confirmed(initial),
    state: if interrupted {
      RestoreFailed
    } else {
      Ready
    },
    disk: if interrupted {
      Rewrite
    } else {
      Idle
    },
    retry_at: 0L,
    delay: 500L,
    record,
    activation: None,
    confirmation: None,
  }
}

///|
/// The activation stays associated with an eventual timeout or restoration,
/// even after a different operator tries to confirm it.
fn[T] Persistence::applying(self : Persistence[T], operation : String?) -> Unit {
  self.activation = operation
  (self.record)(Applying, operation)
}

///|
async fn[T] Persistence::begin(
  self : Persistence[T],
  next : T,
  deadline : Int32,
) -> Unit {
  let saved = self.trial.status().0
  self.trial = Pending(next, saved~, deadline~, trial_id=@router.new_id())
  self.state = Ready
  (self.record)(TrialActive, self.activation)
}

///|
fn[T] Persistence::can_apply(self : Persistence[T]) -> Bool {
  self.trial is Confirmed(_) && self.state is (Ready | Restored)
}

///|
fn[T] Persistence::backoff(self : Persistence[T]) -> Unit {
  self.retry_at = @async.now() + self.delay
  self.delay = (self.delay * 2L).min(30000L)
}

///|
/// A failed apply also comes here with a Confirmed trial. The active value
/// must be restored even when the disk is read-only. Once that succeeds,
/// retry only the disk recovery and never cycle the running services again.
async fn[T] Persistence::rollback(
  self : Persistence[T],
  apply : async (T) -> Unit,
) -> @service.Decision[T] {
  let good = match self.trial {
    Confirmed(value) => value
    Pending(_, saved~, ..) => saved
  }
  let recovered = self.state is (WriteFailed | RestoreFailed)
  (self.record)(RollingBack, self.activation)
  try {
    if self.disk is Idle {
      self.store.check(Restore)
      apply(good)
      self.trial = Confirmed(good)
      if recovered {
        self.disk = Inspect
      }
    }
    if self.disk is Inspect {
      self.disk = if @fs.readdir(self.store.root).contains(
          self.store.name + ".prev",
        ) {
        Rewrite
      } else {
        Idle
      }
    }
    if self.disk is Rewrite {
      self.store.recover(good)
      self.disk = Idle
    }
  } catch {
    err if @async.is_being_cancelled() => raise err
    _ => {
      self.state = RestoreFailed
      self.backoff()
      (self.record)(Failed, self.activation)
      return Keep
    }
  }
  self.state = if recovered { Restored } else { Ready }
  self.delay = 500L
  self.retry_at = 0L
  (self.record)(RolledBack, self.activation)
  self.activation = None
  Restore(good)
}

///|
/// Validate a confirmation once. An expired unconfirmed trial rolls back.
/// A timely confirmation already past rename can only finish synchronization.
async fn[T] Persistence::advance(
  self : Persistence[T],
  confirm~ : async (T, Int32, String) -> Bool,
  apply~ : async (T) -> Unit,
) -> @service.Decision[T] {
  let remaining = self.retry_at - @async.now()
  if remaining > 0L && remaining <= 30000L {
    return Keep
  }
  if self.state == RestoreFailed {
    return self.rollback(apply)
  }
  guard self.trial is Pending(candidate, saved~, deadline~, trial_id~) else {
    return Keep
  }
  if self.state == SyncPending {
    self.store.finish(setup=self.setup) catch {
      err if @async.is_being_cancelled() => raise err
      _ => {
        self.backoff()
        return Keep
      }
    }
    self.state = Ready
  } else {
    let confirmed = confirm(candidate, deadline, trial_id)
    let decision = self.trial.decide(uptime(), confirmed~)
    if decision is (Keep | Restore(_)) &&
      (confirmed || self.confirmation is Some(_)) {
      (self.record)(Rejected, self.confirmation)
      self.confirmation = None
    }
    match decision {
      Keep => return Keep
      Restore(_) => return self.rollback(apply)
      Persist(_) => {
        (self.record)(Saving, self.confirmation)
        self.state = self.store.save(candidate, saved, setup=self.setup)
        if self.state == SyncPending {
          (self.record)(DurabilityUnknown, self.confirmation)
          self.backoff()
        } else if self.state == WriteFailed {
          (self.record)(SaveFailed, self.confirmation)
          self.confirmation = None
        }
        guard self.state == Ready else { return Keep }
      }
    }
  }
  self.trial = Confirmed(candidate)
  self.setup = false
  self.delay = 500L
  self.retry_at = 0L
  (self.record)(Confirmed, self.confirmation)
  self.activation = None
  self.confirmation = None
  Persist(candidate)
}
