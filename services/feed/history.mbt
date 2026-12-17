///|
/// A window is shared across readers. Each open view keeps at most one
/// undelivered frame and shares only its wakeup with the state mailbox.
priv struct HistoryView {
  id : UInt64
  ready : @async.Cond
  mut after : UInt64?
  mut pending : @model.Frame?
  mut yielded : Bool
  mut progress : @model.Maintenance?
  mut progress_sent : Bool
}

///|
priv struct HistoryFeed {
  read : async () -> @model.Journal?
  watch : async (() -> Unit) -> Unit
  views : Map[UInt64, HistoryView]
  demand : @async.Cond
  wake : @async.Cond
  mut dirty : Bool
  mut epoch : UInt64
  mut started : UInt64
}

///|
fn HistoryFeed::new(
  read : async () -> @model.Journal?,
  watch : async (() -> Unit) -> Unit,
) -> HistoryFeed {
  {
    read,
    watch,
    views: {},
    demand: @async.Cond(),
    wake: @async.Cond(),
    dirty: false,
    epoch: 0UL,
    started: 0UL,
  }
}

///|
fn HistoryFeed::invalidate(self : HistoryFeed) -> Unit {
  self.dirty = true
  self.wake.signal()
}

///|
fn Subscription::watch(self : Subscription, id : UInt64?) -> Unit {
  let feed = self.hub.history
  match id {
    Some(id) => {
      if self.view is Some(old) && old.id == id {
        return
      }
      let view : HistoryView = {
        id,
        ready: self.mailbox.ready,
        after: Some(feed.started),
        pending: None,
        yielded: false,
        progress: None,
        progress_sent: false,
      }
      self.view = Some(view)
      feed.views[self.id] = view
      if self.mailbox.outage {
        // The current stage is independent of the first journal read.
        view.ready.signal()
      }
      feed.invalidate()
      feed.demand.signal()
    }
    None =>
      if self.view is Some(_) {
        self.view = None
        feed.views.remove(self.id)
        if feed.views.is_empty() {
          feed.epoch += 1UL
          feed.demand.signal()
        }
      }
  }
}

///|
async fn HistoryFeed::collect(self : HistoryFeed, epoch : UInt64) -> Unit {
  let mut last = None
  while self.epoch == epoch {
    self.dirty = false
    self.started += 1UL
    let next = @async.with_timeout(500, self.read) catch {
      err if @async.is_being_cancelled() => raise err
      _ => None
    }
    guard self.epoch == epoch else { return }
    let changed = last != next
    last = next
    for _, view in self.views {
      // Never relabel an in-flight read with a newly opened view's ID.
      if view.after == Some(self.started) {
        continue
      }
      if changed || view.after is Some(_) {
        view.after = None
        view.pending = Some(History(view.id, next))
        view.ready.signal()
      }
    }
    // Coalesce publication bursts. Also recheck writer liveness and
    // missed notifications independently of state sampling.
    @async.sleep(100)
    ignore(
      @async.with_timeout_opt(5000, () => if !self.dirty { self.wake.wait() }),
    )
  }
}

///|
async fn HistoryFeed::run(self : HistoryFeed) -> Unit {
  while true {
    while self.views.is_empty() {
      self.demand.wait()
    }
    let epoch = self.epoch
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => {
        (self.watch)(() => self.invalidate()) catch {
          err if @async.is_being_cancelled() => raise err
          _ => ()
        }
      })
      group.spawn_bg(no_wait=true, () => self.collect(epoch))
      while self.epoch == epoch {
        self.demand.wait()
      }
    })
  }
}
