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
    trial: @service.Trial::settled(initial),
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
  self.trial = self.trial.begin(next, deadline~, trial_id=@router.new_id())
  self.state = Ready
  (self.record)(TrialActive, self.activation)
}

///|
fn[T] Persistence::can_apply(self : Persistence[T]) -> Bool {
  self.trial.can_begin(writable=self.state is (Ready | Restored))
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
  self.restore(self.trial.saved(), apply)
}

///|
async fn[T] Persistence::restore(
  self : Persistence[T],
  good : T,
  apply : async (T) -> Unit,
) -> @service.Decision[T] {
  let recovered = self.state is (WriteFailed | RestoreFailed)
  (self.record)(RollingBack, self.activation)
  try {
    if self.disk is Idle {
      self.store.check(Restore)
      apply(good)
      self.trial = self.trial.complete(Restored)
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
  now~ : async () -> Int32 = uptime,
) -> @service.Decision[T] {
  let work = self.trial.work(
    self.retry_at - @async.now(),
    restoring=self.state == RestoreFailed,
    replaced=self.state == SyncPending,
  )
  match work {
    Wait => return Keep
    Rollback => return self.rollback(apply)
    Synchronize | Check => ()
  }
  guard self.trial is Pending(candidate, saved, deadline, trial_id) else {
    return Keep
  }
  let committed = if work is Synchronize {
    self.store.finish(setup=self.setup) catch {
      err if @async.is_being_cancelled() => raise err
      _ => {
        self.backoff()
        return Keep
      }
    }
    self.state = Ready
    candidate
  } else {
    let confirmed = confirm(candidate, deadline, trial_id)
    let decision = self.trial.decide(now(), confirmed~)
    if decision is (Keep | Restore(_)) &&
      (confirmed || self.confirmation is Some(_)) {
      (self.record)(Rejected, self.confirmation)
      self.confirmation = None
    }
    match decision {
      Keep => return Keep
      Restore(saved) => return self.restore(saved, apply)
      Persist(value) => {
        (self.record)(Saving, self.confirmation)
        self.state = self.store.save(value, saved, setup=self.setup)
        if self.state == SyncPending {
          (self.record)(DurabilityUnknown, self.confirmation)
          self.backoff()
        } else if self.state == WriteFailed {
          (self.record)(SaveFailed, self.confirmation)
          self.confirmation = None
        }
        guard self.state == Ready else {
          self.trial = self.trial.complete(Incomplete)
          return Keep
        }
        value
      }
    }
  }
  self.trial = self.trial.complete(Saved)
  self.setup = false
  self.delay = 500L
  self.retry_at = 0L
  (self.record)(Confirmed, self.confirmation)
  self.activation = None
  self.confirmation = None
  Persist(committed)
}

///|
/// Hold a matching request through publication even when readiness fails.
/// Publish a storage fault before the active record and recovery after it.
async fn[T] Persistence::poll(
  self : Persistence[T],
  inbox : @router.Inbox[T],
  ready~ : async (T) -> Bool = _ => true,
  apply~ : async (T) -> Unit,
  publish~ : async (@service.Decision[T]) -> Unit,
) -> Unit {
  let kind = self.store.kind
  let previous = self.state
  let pending = self.trial is Pending(_, _, _, _)
  let mut consumed = false
  let decision = self.advance(
    confirm=(candidate, deadline, trial_id) => {
      consumed = inbox.read_confirmation(trial_id, deadline, operation=id => {
        self.confirmation = id
      })
      consumed && @router.storage_allows(Some(kind)) && ready(candidate)
    },
    apply~,
  )
  // The live configuration can be restored while disk repair still fails.
  if self.state != previous || (pending && self.trial is Confirmed(_)) {
    if self.state is (WriteFailed | SyncPending | RestoreFailed) {
      @router.publish(Storage(kind, self.state))
    }
    publish(decision)
    if self.state is (Ready | Restored) {
      @router.publish(Storage(kind, self.state))
    }
  }
  if consumed {
    inbox.finish_confirmation()
  }
}
