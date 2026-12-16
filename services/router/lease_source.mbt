///|
/// Only the public columns and the native deadline survive parsing.
/// An address record is not evidence that a client is connected.
priv struct LeaseRow {
  lease : @model.Lease
  timing : (UInt64, UInt64)?
}

///|
/// Native deadlines are relative to this boot. Preserve the public wall
/// clock contract even if the clock moved since the worker wrote the table.
fn LeaseRow::at(self : LeaseRow, now : UInt64, epoch : UInt64) -> @model.Lease {
  guard self.timing is Some((expiry, end)) else { return self.lease }
  if end <= now {
    if expiry > 0UL && expiry <= epoch {
      self.lease
    } else {
      {
        ..self.lease,
        expires: if epoch > 0UL {
          epoch.to_string()
        } else {
          "*"
        },
      }
    }
  } else if expiry > epoch && expiry - epoch == end - now {
    self.lease
  } else {
    let projected = epoch + (end - now)
    {
      ..self.lease,
      expires: if projected > epoch {
        projected.to_string()
      } else {
        "*"
      },
    }
  }
}

///|
/// The manager reads one complete table at a time. Neither timestamps nor
/// worker-local revision counters alone distinguish a replacement worker.
#derive(Eq)
priv struct LeaseStamp {
  table : @fs.Timestamp
  pidfile : @fs.Timestamp?
  storage : @fs.Timestamp?
  active : @fs.Timestamp?
}

///|
priv struct CurrentLeases {
  instance : @service.Instance
  owner : Owner?
  stamp : LeaseStamp
  revision : UInt64
  at : UInt64
  rows : Array[LeaseRow]
  pool : @model.PoolOccupancy?
  storage : @model.LeaseStorage?
}

///|
priv struct LeaseSource {
  pidfile : String
  native : Bool
  mut watching : Bool
  mut revision : UInt64
  mut generation : UInt64
  mut current : CurrentLeases?
}

///|
fn LeaseSource::LeaseSource(profile : String?) -> LeaseSource {
  // Only combined dnsmasq owns leases under dns.pid. With native DNS,
  // DHCP-only dnsmasq has its own pidfile but no native storage status.
  let (pidfile, native) = match profile {
    Some("dhcp" | "native") => ("dhcp.pid", true)
    Some("split" | "dns") => ("dhcp.pid", false)
    _ => ("dns.pid", false)
  }
  {
    pidfile,
    native,
    watching: false,
    revision: 0UL,
    generation: 0UL,
    current: None,
  }
}

///|
fn LeaseSource::relevant(self : LeaseSource, path : String) -> Bool {
  path == Record::Leases.name() ||
  path == self.pidfile ||
  (self.native && path == Record::LeaseStorage.name())
}

///|
fn LeaseSource::affects(self : LeaseSource, event : @fs.FsEvent) -> Bool {
  match event {
    Create(path) | Modify(path) | Remove(path) => self.relevant(path)
    Rename(old~, new~) => self.relevant(old) || self.relevant(new)
  }
}

///|
fn LeaseSource::invalidate(self : LeaseSource) -> Unit {
  self.revision += 1UL
}

///|
fn LeaseSource::listening(self : LeaseSource, enabled : Bool) -> Unit {
  self.watching = enabled
  self.current = None
  self.invalidate()
}

///|
/// A retained table remains useful if the worker is absent. An ambiguous
/// PID does not identify a worker and never grants control or proves health.
async fn State::lease_owner(self : State) -> Owner? {
  try {
    let path = self.root + "/" + self.leases.pidfile
    let pid = @string.parse_int(@fs.read_text(path).trim(), radix=10)
    guard pid > 1 else { return None }
    owner_of(@fs.read_text("/proc/\{pid}/stat"))
  } catch {
    err if @async.is_being_cancelled() => raise err
    _ => None
  }
}

///|
async fn State::lease_stamp(self : State, names~ : Bool = false) -> LeaseStamp {
  async fn modified(path : String) -> @fs.Timestamp? {
    Some(@fs.ctime(path)) catch {
      err if @async.is_being_cancelled() => raise err
      _ => None
    }
  }
  let active = if names { Some(@fs.ctime(self.path(Active))) } else { None }
  {
    active,
    table: @fs.ctime(self.path(Leases)),
    pidfile: modified(self.root + "/" + self.leases.pidfile),
    storage: if self.leases.native {
      modified(self.path(LeaseStorage))
    } else {
      None
    },
  }
}

///|
/// Never treat a queued notification as data. Reopen the current path and
/// discard work overtaken by a replacement, a rewrite or another hint.
fn LeaseSource::accept(
  self : LeaseSource,
  revision : UInt64,
  stamp : LeaseStamp,
  owner : Owner?,
  at : UInt64,
  table : (Array[LeaseRow], @model.PoolOccupancy?),
  storage : @model.LeaseStorage?,
) -> CurrentLeases? {
  guard revision == self.revision else { return None }
  // One completion consumes its ticket even without a watcher event.
  // A later completion from the same read generation cannot overwrite it.
  self.revision += 1UL
  if !(self.current is Some(previous) &&
    previous.owner == owner &&
    previous.stamp.pidfile == stamp.pidfile) {
    self.generation += 1UL
  }
  let instance : @service.Instance = {
    subnet: Lan,
    role: Dhcp,
    epoch: self.generation,
  }
  let next : CurrentLeases = {
    instance,
    owner,
    stamp,
    revision: self.revision,
    at,
    rows: table.0,
    pool: table.1,
    storage,
  }
  self.current = Some(next)
  Some(next)
}

///|
/// A metadata check on each shared sample catches lost notifications.
/// Force a full read after five seconds even on a coarse filesystem with
/// equal stamps. If the watcher fails, every tick reads the whole table.
async fn State::current_leases(
  self : State,
  now : UInt64,
  names~ : Bool = false,
) -> CurrentLeases {
  let source = self.leases
  for _ in 0..<2 {
    let revision = source.revision
    let stamp = self.lease_stamp(names~)
    if source.watching &&
      source.current is Some(last) &&
      last.revision == source.revision &&
      last.stamp == stamp &&
      now >= last.at &&
      now - last.at < 5UL {
      return last
    }
    let owner = self.lease_owner()
    let table = if names {
      source.name_table(self.path(Leases))
    } else {
      parse_leases(@fs.read_lines(self.path(Leases)))
    }
    let storage = if source.native { Some(self.lease_storage()) } else { None }
    if self.lease_stamp(names~) == stamp &&
      source.accept(revision, stamp, owner, now, table, storage)
      is Some(current) {
      return current
    }
  }
  fail("lease table changed during reconciliation")
}

///|
/// The write gate never uses this cache. A failed read has no clock,
/// unlike a successful empty snapshot, and must not revive cached rows.
async fn State::lease_table(
  self : State,
  now? : UInt64,
  wall? : UInt64,
) -> (Array[@model.Lease], UInt64?, @model.PoolOccupancy?) {
  try {
    let at = match now {
      Some(value) => value
      None => @metrics.uptime_seconds()
    }
    let epoch = wall.unwrap_or_else(() => @env.now() / 1000UL)
    let table = self.current_leases(at)
    (table.rows.map(row => row.at(at, epoch)), Some(epoch), table.pool)
  } catch {
    err if @async.is_being_cancelled() => raise err
    _ => {
      self.leases.current = None
      ([], None, None)
    }
  }
}

///|
/// An unavailable table can be the worker's loading or fault sentinel.
/// Keep that diagnosis without ever publishing an old lease or pool.
async fn State::lease_snapshot(
  self : State,
  now : UInt64,
  wall? : UInt64,
) -> (Array[@model.Lease], UInt64?, @model.DhcpStatus?) {
  let (rows, epoch, pool) = self.lease_table(now~, wall?)
  guard self.leases.native else { return (rows, epoch, None) }
  let storage = match self.leases.current {
    Some({ storage: Some(value), .. }) => value
    _ => self.lease_storage()
  }
  let status = dhcp_status(storage, pool)
  guard status.pool is Some(_) else {
    self.leases.current = None
    return ([], None, Some(status))
  }
  (rows, epoch, Some(status))
}

///|
/// A manager-local generation for resynchronizing existing subscriptions.
/// No process identity or private lease field crosses the feed boundary.
pub fn lease_generation() -> UInt64 {
  match live.leases.current {
    Some(table) => table.instance.epoch
    None => 0UL
  }
}
