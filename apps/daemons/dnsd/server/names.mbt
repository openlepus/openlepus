///|
/// Index a full wired snapshot once. Only the nearest lease or source
/// deadline needs checking on the query path, including before a queued
/// response is written.
struct LeaseNames {
  changed : @async.Cond
  mut refreshing : Bool
  mut version : UInt64
  mut index : @dns.LanNames?
  mut bindings : Array[(String, UInt32, UInt64)]
  mut sampled_at : UInt64
  mut valid_until : UInt64
  mut next : UInt64
}

///|
fn LeaseNames::new() -> LeaseNames {
  {
    changed: @async.Cond(),
    refreshing: false,
    version: 0UL,
    index: None,
    bindings: [],
    sampled_at: 0UL,
    valid_until: 0UL,
    next: 0UL,
  }
}

///|
fn LeaseNames::discard(self : LeaseNames) -> Unit {
  if self.index is Some(_) {
    self.version += 1UL
  }
  self.index = None
  self.bindings = []
  self.valid_until = 0UL
}

///|
fn LeaseNames::advance(self : LeaseNames, now : UInt64) -> Unit {
  guard self.valid_until != 0UL else { return }
  guard now >= self.sampled_at && now < self.valid_until else {
    self.clear()
    return
  }
  self.sampled_at = now
  guard now >= self.next else { return }
  let rows = []
  let mut next = self.valid_until
  for (name, address, deadline) in self.bindings {
    if deadline > now {
      next = next.min(deadline)
      rows.push((name, address))
    }
  }
  self.index = @dns.LanNames::new(rows[:])
  self.next = next
  self.version += 1UL
}

///|
fn lease_address(text : String) -> UInt32? {
  guard text.length() <= 15 else { return None }
  let ip = @socket.IpAddr(text) catch { _ => return None }
  guard ip is Ipv4(raw) && ip.to_string() == text else { return None }
  Some(raw)
}

///|
/// Displayable, expired and out-of-pool leases can outlive a change of
/// LAN settings. Only an unambiguous, time-bounded binding grants a name.
pub fn LeaseNames::replace(
  self : LeaseNames,
  settings : @model.Settings,
  rows : Array[@model.Lease],
  epoch : UInt64,
  sampled_at : UInt64,
  valid_until : UInt64,
) -> Unit {
  self.clear()
  guard rows.length() <= 4096 &&
    settings.problem() is None &&
    lease_address(settings.first) is Some(first) &&
    lease_address(settings.last) is Some(last) else {
    return
  }
  let addresses : Map[UInt32, Unit] = Map([])
  let bindings = []
  for row in rows {
    guard row.lifetime(Some(epoch)) is Remaining(seconds) &&
      lease_address(row.address) is Some(ip) &&
      first <= ip &&
      ip <= last else {
      continue
    }
    guard !addresses.contains(ip) else { return }
    addresses[ip] = ()
    guard !row.name.is_empty() &&
      @model.mac_address(row.mac) is Some(mac) &&
      mac != "00:00:00:00:00:00" &&
      mac[1] is ('0' | '2' | '4' | '6' | '8' | 'a' | 'c' | 'e') &&
      !settings.protects(row.address, Some(mac)) else {
      continue
    }
    bindings.push((row.name, ip, sampled_at + seconds))
  }
  self.bindings = bindings
  self.sampled_at = sampled_at
  self.valid_until = valid_until
  self.next = sampled_at
  self.advance(sampled_at)
}

///|
/// The adapter supplies the same clock used for the lease sample. No file or worker lookup takes place on the request path.
fn LeaseNames::snapshot(
  self : LeaseNames,
  clock : () -> Int64 raise,
) -> @dns.LeaseView {
  if self.index is Some(_) {
    try clock() catch {
      _ => self.clear()
    } noraise {
      ms => self.advance((ms / 1000L).reinterpret_as_uint64())
    }
  }
  { version: self.version, index: self.index, }
}

///|
pub fn LeaseNames::refresh(self : LeaseNames) -> Unit {
  self.discard()
  self.refreshing = true
}

///|
pub fn LeaseNames::clear(self : LeaseNames) -> Unit {
  self.discard()
  if self.refreshing {
    self.refreshing = false
    self.changed.broadcast()
  }
}

///|
/// Bound the total wait across overlapping changes. Never hold a writer
/// or extend the authority of the previous table during a refresh.
async fn LeaseNames::await_refresh(self : LeaseNames) -> Unit {
  if self.refreshing {
    ignore(
      @async.with_timeout_opt(50, () => {
        while self.refreshing {
          self.changed.wait()
        }
      }),
    )
  }
}
