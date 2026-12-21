///|
/// An instance-owned table, sorted by address. Work and storage are bounded
/// by the supplied capacity, independently of the size of the IPv4 prefix.
struct Store {
  scope : Scope
  capacity : Int32
  guard_second : Bool
  mut rows : FixedArray[@table.Row[Occupancy[Lease]]]
  mut size : Int32
  changes : Array[Change]
  mut generation : UInt64
  mut revision : UInt64
  mut epoch : Ref[Unit]
  mut now : UInt64
  mut running : Bool
  mut restored : Bool
}

///|
/// Allocate one table per attached scope. Recovery always starts empty.
/// Set `guard_second` if the adapter truncates fractional seconds. A lease
/// or quarantine remains occupied through its deadline second without
/// advertising the extra time to clients. Use the same setting on restore.
///
/// ```mbt check
/// test {
///   assert_true(@dhcp.Store::new(Rescue, 8) is Some(_))
///   assert_true(@dhcp.Store::new(Lan, 8, guard_second=true) is Some(_))
///   assert_true(@dhcp.Store::new(Lan, 0) is None)
/// }
/// ```
pub fn Store::new(
  scope : Scope,
  capacity : Int32,
  guard_second~ : Bool = false,
) -> Store? {
  guard capacity is (1..<=4096) else { return None }
  Some({
    scope,
    capacity,
    guard_second,
    rows: @table.empty(),
    size: 0,
    changes: [],
    generation: 0UL,
    revision: 0UL,
    epoch: Ref(()),
    now: 0UL,
    running: false,
    restored: false,
  })
}

///|
fn Store::occupied(self : Store, deadline : UInt64, now : UInt64) -> Bool {
  @rules.occupied(deadline, now, self.guard_second)
}

///|
fn Store::record(self : Store, event : Event) -> Unit {
  self.revision += 1UL
  // A retained reply can outlive a numeric revision. Rotate its identity
  // only on wrap, without retaining a history of previous epochs.
  if self.revision == 0UL {
    self.epoch = Ref(())
  }
  if self.changes.length() == 32 {
    ignore(self.changes.remove(0))
  }
  self.changes.push({ revision: self.revision, at: self.now, event, })
}

///|
/// Leave room for the longest finite lease. Reject an invalid clock
/// sample before it can expire the table or wrap a new deadline.
fn Store::accepts_time(self : Store, now : UInt64) -> Bool {
  @rules.valid_time(self.now, now)
}

///|
/// Pools, reservations and restored addresses exclude zero. A marked
/// row or unused cell contains no client data.
let vacant : @table.Row[Occupancy[Lease]] = { address: 0U, state: Held(0UL), }

///|
fn Store::slots(self : Store) -> ArrayView[@table.Row[Occupancy[Lease]]] {
  self.rows[:self.size]
}

///|
/// Indices stay valid only until insertion or compaction.
fn Store::find(self : Store, address : UInt32) -> Int32? {
  let i = @table.locate(self.rows, self.size, address)
  if i < self.size && self.rows[i].address == address {
    Some(i)
  } else {
    None
  }
}

///|
fn Store::set(self : Store, i : Int32, state : Occupancy[Lease]) -> Unit {
  @table.edit(self.rows, self.size, i, { address: self.rows[i].address, state, })
}

///|
/// Callbacks may update the current slot and record events. Search
/// resumes only once all marked rows have been removed.
#locals(keep)
fn Store::retain(
  self : Store,
  keep : (Int32, @table.Row[Occupancy[Lease]]) -> Bool,
) -> Unit {
  let mut removed = false
  for i in 0..<self.size {
    if !keep(i, self.rows[i]) {
      @table.edit(self.rows, self.size, i, vacant)
      removed = true
    }
  }
  if removed {
    self.size = @table.compact(self.rows, self.size, vacant)
  }
}

///|
fn Store::insert(
  self : Store,
  address : UInt32,
  state : Occupancy[Lease],
) -> Bool {
  let index = @table.insertion_at(self.rows, self.size, self.capacity, address)
  guard index >= 0 else { return false }
  if self.size == self.rows.length() {
    self.rows = @table.grow_rows(self.rows, self.capacity, vacant)
  }
  @table.insert(self.rows, self.size, index, { address, state, })
  self.size += 1
  true
}

///|
/// Import previously confirmed bindings on this boot only. The adapter
/// validates the boot identity and clock. Stage the complete list before
/// changing the table. Old pool addresses stay protected until expiry.
pub fn Store::restore(
  self : Store,
  bindings : Array[Lease],
  now : UInt64,
  conflicts~ : Array[AddressHold] = [],
  holds~ : Array[AddressHold] = [],
) -> Bool {
  guard self.scope != Rescue &&
    self.generation == 0UL &&
    !self.restored &&
    @table.fits(
      self.capacity,
      bindings.length(),
      conflicts.length(),
      holds.length(),
    ) &&
    self.accepts_time(now) else {
    return false
  }
  guard stage_rows(
      bindings,
      conflicts,
      holds,
      now,
      self.guard_second,
      self.capacity,
    )
    is Some(rows) else {
    return false
  }
  self.rows = rows
  self.size = rows.length()
  self.restored = true
  self.now = now
  true
}

///|
/// Staging has no handle to the destination store. All fallible checks,
/// including the last address comparison, precede publication.
fn stage_rows(
  bindings : Array[Lease],
  conflicts : Array[AddressHold],
  holds : Array[AddressHold],
  now : UInt64,
  guard_second : Bool,
  limit : Int32,
) -> FixedArray[@table.Row[Occupancy[Lease]]]? {
  let staged : Array[@table.Row[Occupancy[Lease]]] = []
  let clients : Map[Client, Bool] = Map([])
  for lease in bindings {
    if !@rules.occupied(lease.expires_at, now, guard_second) {
      continue
    }
    let key = lease.client()
    guard unicast(lease.address) &&
      lease.expires_at - now < 0xffffffffUL &&
      valid_client(lease.chaddr, lease.client_id, lease.hostname) &&
      !clients.contains(key) else {
      return None
    }
    clients[key] = true
    staged.push({ address: lease.address, state: Assigned(lease, None, None), })
  }
  for conflict in conflicts {
    if !@rules.occupied(conflict.expires_at, now, guard_second) {
      continue
    }
    guard unicast(conflict.address) && conflict.expires_at - now <= 600UL else {
      return None
    }
    staged.push({
      address: conflict.address,
      state: Quarantined(conflict.expires_at),
    })
  }
  for hold in holds {
    if !@rules.occupied(hold.expires_at, now, guard_second) {
      continue
    }
    guard unicast(hold.address) && hold.expires_at - now < 0xffffffffUL else {
      return None
    }
    staged.push({ address: hold.address, state: Held(hold.expires_at), })
  }
  staged.sort_by((a, b) => a.address.compare(b.address))
  @table.approve(FixedArray::from_array(staged), limit)
}

///|
/// Discard all pending transactions while retaining live leases and
/// quarantines. A late callback cannot authorize a new-generation ACK.
fn Store::retire(self : Store) -> Unit {
  self.running = false
  self.retain((i, row) => {
    self.apply_sweep(i, @state.retire(row.state), silent=true)
  })
}

///|
fn Store::protects(
  self : Store,
  state : Occupancy[Lease],
  now : UInt64,
) -> Bool {
  match state {
    Assigned(lease, _, _) => self.occupied(lease.expires_at, now)
    Quarantined(until) | Held(until) => self.occupied(until, now)
    Pending(_) | Checking(_, _) => false
  }
}

///|
fn Store::advance(self : Store, now : UInt64) -> Unit {
  if self.now == now {
    return
  }
  self.now = now
  self.retain((i, row) => {
    // Read the state once. Most ticks leave the entire table untouched.
    let state = row.state
    let live = self.protects(state, now)
    let step = @state.advance(state, now, live)
    step is Keep || self.apply_sweep(i, step, silent=false)
  })
}

///|
/// The retiring generation publishes no more events. Expiry precedes
/// the promotion of a surviving offer at the same address.
fn Store::apply_sweep(
  self : Store,
  i : Int32,
  step : @state.Sweep[Lease],
  silent~ : Bool,
) -> Bool {
  let address = self.rows[i].address
  match step {
    Keep => true
    Available => {
      self.record(Available(address))
      false
    }
    Expire => {
      self.record(Expired(address))
      false
    }
    Promote(next) => {
      self.record(Expired(address))
      self.set(i, next)
      true
    }
    Withdraw => {
      if !silent {
        self.record(Withdrawn(address))
      }
      false
    }
    Detach(next) => {
      self.set(i, next)
      if !silent {
        self.record(Withdrawn(address))
      }
      true
    }
  }
}

///|
fn Engine::next_free(self : Engine, request : Request) -> UInt32? {
  let store = self.store
  let pool = self.pool
  guard store.size < store.capacity else { return None }
  if self.reservation(request.chaddr) is Some(ip) {
    return if store.find(ip) is None { Some(ip) } else { None }
  }
  if request.requested is Some(ip) &&
    pool.contains(ip) &&
    !self.reserved(ip) &&
    store.find(ip) is None {
    return Some(ip)
  }
  // Skip the sorted occupied prefix and at most 32 additional addresses,
  // regardless of the number of hosts on this network.
  let mut next = pool.first
  let mut i = 0
  while next <= pool.last {
    while i < store.size && store.rows[i].address < next {
      i += 1
    }
    if (i == store.size || store.rows[i].address > next) && !self.reserved(next) {
      return Some(next)
    }
    next += 1U
  }
  None
}
