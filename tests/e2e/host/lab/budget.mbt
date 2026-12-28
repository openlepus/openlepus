///|
/// Admit a whole topology before boot. Waiting for a second permit after
/// starting a router could deadlock its peer or consume a real lease.
pub(all) enum Topology {
  Lan
  Exclusive
  Single
  Routing
  Background
}

///|
/// Per host-test executable. Three router/peer pairs or two three-node
/// networks fit the same budget. Keep real lease waits off the foreground
/// lane. Rescue cold boots need exclusive access even with only one peer.
priv struct Budget {
  slots : @async.Semaphore
  admission : @async.Mutex
  foreground : @async.Mutex
  background : @async.Mutex
}

///|
const GUEST_LIMIT = 6

///|
fn Budget::new() -> Budget {
  {
    slots: @async.Semaphore(GUEST_LIMIT),
    admission: @async.Mutex(),
    foreground: @async.Mutex(),
    background: @async.Mutex(),
  }
}

///|
let budget : Budget = Budget::new()

///|
async fn Budget::reserve(self : Budget, topology : Topology) -> () -> Unit {
  let (count, lane) = match topology {
    Lan => (2, None)
    Single => (1, None)
    Exclusive => (GUEST_LIMIT, None)
    Routing => (3, Some(self.foreground))
    Background => (3, Some(self.background))
  }
  if lane is Some(lock) {
    lock.acquire()
  }
  let mut held = 0
  fn release() {
    for _ in 0..<held {
      self.slots.release()
    }
    if lane is Some(lock) {
      lock.release()
    }
  }
  errdefer release()
  // Only one waiter may hold a partial reservation. Active cases can
  // release without this lock, including during cancellation.
  self.admission.acquire()
  defer self.admission.release()
  while held < count {
    self.slots.acquire()
    held += 1
  }
  release
}

///|
#callsite(autofill(loc))
pub async fn reserve(topology : Topology, loc~ : SourceLoc) -> () -> Unit {
  let queued = timer("host-queue", loc~)
  let release = budget.reserve(topology)
  queued()
  release
}
