///|
/// An instance-owned table, sorted by address. Work and storage are bounded
/// by the supplied capacity, independently of the size of the IPv4 prefix.
struct Store {
  scope : Scope
  capacity : Int32
  guard_second : Bool
  slots : Array[Slot]
  changes : Array[Change]
  mut generation : UInt64
  mut revision : UInt64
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
    slots: [],
    changes: [],
    generation: 0UL,
    revision: 0UL,
    now: 0UL,
    running: false,
    restored: false,
  })
}

///|
fn Store::occupied(self : Store, deadline : UInt64, now : UInt64) -> Bool {
  deadline > now || (self.guard_second && deadline == now)
}

///|
fn Store::record(self : Store, event : Event) -> Unit {
  self.revision += 1UL
  if self.changes.length() == 32 {
    ignore(self.changes.remove(0))
  }
  self.changes.push({ revision: self.revision, at: self.now, event, })
}

///|
/// Leave room for the longest finite lease. Reject an invalid clock
/// sample before it can expire the table or wrap a new deadline.
fn Store::accepts_time(self : Store, now : UInt64) -> Bool {
  now >= self.now && now <= 0xffffffff00000000UL
}

///|
fn Store::find(self : Store, address : UInt32) -> Slot? {
  match self.slots.binary_search_by(row => row.address.compare(address)) {
    Ok(index) => Some(self.slots[index])
    Err(_) => None
  }
}

///|
fn Store::insert(self : Store, address : UInt32, state : Occupancy) -> Bool {
  guard self.slots.length() < self.capacity &&
    self.slots.binary_search_by(row => row.address.compare(address))
    is Err(index) else {
    return false
  }
  self.slots.insert(index, { address, state, })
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
    bindings.length() <= self.capacity &&
    conflicts.length() <= self.capacity - bindings.length() &&
    holds.length() <= self.capacity - bindings.length() - conflicts.length() &&
    self.accepts_time(now) else {
    return false
  }
  let staged : Array[Slot] = []
  let clients : Map[Client, Bool] = Map([])
  for lease in bindings {
    if !self.occupied(lease.expires_at, now) {
      continue
    }
    let key = lease.client()
    guard unicast(lease.address) &&
      lease.expires_at - now < 0xffffffffUL &&
      valid_client(lease.chaddr, lease.client_id, lease.hostname) &&
      !clients.contains(key) else {
      return false
    }
    clients[key] = true
    staged.push({ address: lease.address, state: Assigned(lease, None, None), })
  }
  for conflict in conflicts {
    if !self.occupied(conflict.expires_at, now) {
      continue
    }
    guard unicast(conflict.address) && conflict.expires_at - now <= 600UL else {
      return false
    }
    staged.push({
      address: conflict.address,
      state: Quarantined(conflict.expires_at),
    })
  }
  for hold in holds {
    if !self.occupied(hold.expires_at, now) {
      continue
    }
    guard unicast(hold.address) && hold.expires_at - now < 0xffffffffUL else {
      return false
    }
    staged.push({ address: hold.address, state: Held(hold.expires_at), })
  }
  staged.sort_by((a, b) => a.address.compare(b.address))
  for i in 1..<staged.length() {
    if staged[i - 1].address == staged[i].address {
      return false
    }
  }
  self.slots.append(staged)
  self.restored = true
  self.now = now
  true
}

///|
/// Discard all pending transactions while retaining live leases and
/// quarantines. A late callback cannot authorize a new-generation ACK.
fn Store::retire(self : Store) -> Unit {
  self.running = false
  self.slots.retain(row => {
    match row.state {
      Pending(_) | Checking(_, _) => false
      Assigned(lease, _, _) => {
        row.state = Assigned(lease, None, None)
        true
      }
      Quarantined(_) | Held(_) => true
    }
  })
}

///|
fn Store::advance(self : Store, now : UInt64) -> Unit {
  if self.now == now {
    return
  }
  self.now = now
  self.slots.retain(row => {
    match row.state {
      Checking(p, _) if p.expires_at <= now => {
        self.record(Withdrawn(row.address))
        false
      }
      Pending(p) if p.expires_at <= now => {
        self.record(Withdrawn(row.address))
        false
      }
      Quarantined(until) | Held(until) if !self.occupied(until, now) => {
        self.record(Available(row.address))
        false
      }
      Assigned(lease, receipt, proposal) =>
        if !self.occupied(lease.expires_at, now) {
          self.record(Expired(row.address))
          if proposal is Some(p) && p.expires_at > now {
            row.state = Pending(p)
            true
          } else {
            false
          }
        } else {
          if proposal is Some(p) && p.expires_at <= now {
            row.state = Assigned(lease, receipt, None)
            self.record(Withdrawn(row.address))
          }
          true
        }
      _ => true
    }
  })
}

///|
fn Engine::next_free(self : Engine, request : Request) -> UInt32? {
  let store = self.store
  let pool = self.pool
  guard store.slots.length() < store.capacity else { return None }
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
    while i < store.slots.length() && store.slots[i].address < next {
      i += 1
    }
    if (i == store.slots.length() || store.slots[i].address > next) &&
      !self.reserved(next) {
      return Some(next)
    }
    next += 1U
  }
  None
}
