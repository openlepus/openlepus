///|
/// A handle captures a single generation. The store is the sole writer
/// fence for synchronous operations on this scope.
struct Engine {
  store : Store
  pool : Pool
  generation : UInt64
  reservations : Array[Reservation]
}

///|
fn Store::next_generation(
  self : Store,
  pool : Pool,
  now : UInt64,
  reservations : Array[Reservation],
) -> UInt64? {
  guard self.accepts_time(now) &&
    @state.successor(self.generation) is Some(generation) &&
    pool.valid(self.scope) &&
    pool.valid_reservations(self.scope, reservations) else {
    return None
  }
  // A pool change must not assign the server an address still in use.
  guard !self
    .slots()
    .any(row => {
      pool.infrastructure(row.address) && self.protects(row.state, now)
    }) else {
    return None
  }
  Some(generation)
}

///|
fn Store::activate(
  self : Store,
  generation : UInt64,
  pool : Pool,
  now : UInt64,
  reservations : Array[Reservation],
) -> Engine {
  self.generation = generation
  self.changes.clear()
  self.running = true
  self.advance(now)
  self.record(Started)
  {
    store: self,
    pool,
    generation: self.generation,
    reservations: reservations.copy(),
  }
}

///|
/// Claim an idle store. Use monotonic seconds for every call, including
/// restore. The adapter supplies one shared store per served interface.
/// Only Lan accepts reservations, up to 32 distinct in-pool assignments.
pub fn Engine::start(
  store : Store,
  pool : Pool,
  now : UInt64,
  reservations~ : Array[Reservation] = [],
) -> Engine? {
  guard !store.running &&
    store.next_generation(pool, now, reservations) is Some(generation) else {
    return None
  }
  Some(store.activate(generation, pool, now, reservations))
}

///|
/// Check again before delivering a reply after asynchronous work.
pub fn Engine::current(self : Engine) -> Bool {
  @rules.writer(self.store.running, self.store.generation, self.generation)
}

///|
/// Invalid replacements leave the running pool and its offers untouched.
/// Rollback is another replacement, never revival of an old handle.
/// Supply the complete reservation list each time. Omitting it clears it.
pub fn Engine::replace(
  self : Engine,
  pool : Pool,
  now : UInt64,
  reservations~ : Array[Reservation] = [],
) -> Engine? {
  guard self.current() &&
    self.store.next_generation(pool, now, reservations) is Some(generation) else {
    return None
  }
  self.store.retire()
  Some(self.store.activate(generation, pool, now, reservations))
}

///|
pub fn Engine::stop(self : Engine) -> Unit {
  if self.current() {
    self.store.retire()
  }
}

///|
/// Advance deadlines even on an idle link. Return true on a visible change.
pub fn Engine::tick(self : Engine, now : UInt64) -> Bool {
  guard self.current() && self.store.accepts_time(now) else { return false }
  let before = self.store.revision
  self.store.advance(now)
  self.store.revision != before
}

///|
/// A snapshot owns its arrays. Count only addresses in the active range
/// but report all live leases, including clients outside a shrunken pool.
/// Available counts free dynamic addresses up to the remaining store
/// capacity. An idle reservation is excluded. An occupied one already
/// counts once as offered, bound, held or declined.
pub fn Engine::snapshot(self : Engine) -> Snapshot? {
  guard self.current() else { return None }
  let store = self.store
  let leases = []
  let conflicts = []
  let holds = []
  let mut held = 0
  let mut bound = 0
  let mut offered = 0
  let mut declined = 0
  let mut checking = 0
  for row in store.slots() {
    let in_range = self.pool.contains(row.address)
    match row.state {
      Assigned(lease, _, _) => {
        leases.push(lease)
        if in_range {
          bound += 1
        }
      }
      Pending(_) => offered += 1
      Checking(_, _) => checking += 1
      Held(expires_at) => {
        holds.push({ address: row.address, expires_at, })
        if in_range {
          held += 1
        }
      }
      Quarantined(expires_at) => {
        conflicts.push({ address: row.address, expires_at, })
        if in_range {
          declined += 1
        }
      }
    }
  }
  let total = (self.pool.last - self.pool.first).reinterpret_as_int() + 1
  let mut unused = 0
  for reservation in self.reservations {
    if store.find(reservation.address) is None {
      unused += 1
    }
  }
  let free = total - bound - offered - declined - held - unused - checking
  let available = free.min(store.capacity - store.size)
  Some({
    scope: store.scope,
    generation: self.generation,
    revision: store.revision,
    pool: self.pool,
    leases,
    conflicts,
    holds,
    counts: { total, available, offered, bound, declined, held, },
    changes: store.changes.copy(),
  })
}

///|
/// Synchronous operation for callers without link checks. Both service
/// adapters start with begin instead, including for retransmissions.
pub fn Engine::receive(
  self : Engine,
  now : UInt64,
  request : Request,
) -> Reply? {
  self.prepare(now, request).map(p => p.reply)
}

///|
fn Engine::step(
  self : Engine,
  now : UInt64,
  request : Request,
  checks : Int32,
) -> Action {
  guard self.current() &&
    self.store.accepts_time(now) &&
    (
      request.parameters is None ||
      (request.parameters is Some(p) && p.length() <= 255)
    ) &&
    valid_client(request.chaddr, request.client_id, request.hostname) &&
    client_message(
      request.kind,
      request.ciaddr,
      request.requested,
      request.server_id,
      request.lease_seconds,
    ) else {
    return Done(None)
  }
  let store = self.store
  store.advance(now)
  let key = request.client()
  guard request.kind == Inform || self.allows_hardware(key, request.chaddr) else {
    return Done(None)
  }
  let reply = match request.kind {
    Discover => return self.discover(request, key, checks)
    Request => self.request(request, key)
    Inform =>
      if self.pool.host(request.ciaddr) &&
        request.ciaddr != self.pool.network.server_id {
        Some({ kind: Ack, yiaddr: 0U, lease_seconds: None, })
      } else {
        None
      }
    Decline | Release => {
      let address = request.requested.unwrap_or(request.ciaddr)
      guard request.server_id == Some(self.pool.network.server_id) &&
        store.find(address) is Some(i) else {
        return Done(None)
      }
      let state = store.rows[i].state
      match
        @state.remove(
          state,
          belongs=state.belongs_to(key),
          decline=request.kind == Decline,
        ) {
        Decline => store.quarantine(i)
        Release => {
          store.retain((j, _) => i != j)
          store.record(Released(address))
        }
        Ignore => ()
      }
      None
    }
  }
  Done(self.pending(request, reply))
}
