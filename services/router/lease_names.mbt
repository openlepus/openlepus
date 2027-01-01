///|
/// A live wired lease view for consumers which require a current worker.
/// The public expiry column is relative to epoch. The sample and its
/// freshness limit are in whole seconds of Linux boot time.
pub struct WiredLeases {
  settings : @model.Settings
  rows : Array[@model.Lease]
  epoch : UInt64
  sampled_at : UInt64
  valid_until : UInt64
}

///|
/// Display readers accept historical four-column records. Name grants
/// require a complete current provider file. Bound the file and each
/// row before parsing, including the optional dnsmasq client identifier.
async fn LeaseSource::name_table(
  self : LeaseSource,
  path : String,
) -> (Array[LeaseRow], @model.PoolOccupancy?) {
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  let size = file.size()
  guard file.kind() == Regular && size is (0L..<=5242880L) else {
    fail("invalid lease file")
  }
  if size == 0L && !self.native {
    return ([], None)
  }
  let text = @utf8.decode(file.read_exactly(size.to_int()))
  guard text.has_suffix("\n") else { fail("partial lease file") }
  let table = LeaseTable()
  let mut records = 0
  let mut count = 0
  for line in text.split("\n") {
    if line.is_empty() {
      continue
    }
    guard line.length() <= 1280 && records < 12289 else {
      fail("oversized lease file")
    }
    let fields = line.split(" ").to_array()
    match fields {
      ["#pool", ..] if self.native => ()
      ["#declined" | "#held", _, _] if self.native => ()
      [_, _, _, _, "*", "*", _] if self.native => count += 1
      [_, _, _, _, client] if !self.native && !client.is_empty() => count += 1
      _ => fail("unexpected lease format")
    }
    guard count <= 4096 else { fail("too many leases") }
    records += 1
    table.add(fields)
  }
  // The dashboard can collapse a repeated row for display. Do not
  // resolve conflicting client names by their order in the file.
  guard table.rows.length() == count else { fail("ambiguous lease table") }
  (table.rows, table.pool)
}

///|
fn worker_uplink() -> String? {
  let wan = @env.get_env_var("OPENLEPUS_WAN")
  if wan is Some(w) &&
    @env.get_env_var("OPENLEPUS_LAN") is Some(l) &&
    @ports.r3_pair(w, l) {
    // The manager inherits the boot pair even after the controller has
    // resolved a different uplink for the worker.
    let layout = @ports.r3_layout() catch { _ => return wan }
    return Some(layout.wan)
  }
  wan
}

///|
/// Do not authorize a display-only table, a radio worker, a recycled
/// PID, or a different role of the same multi-call executable.
fn LeaseSource::matches_worker(
  self : LeaseSource,
  command : String,
  settings : @model.Settings,
  uplink~ : String? = worker_uplink(),
  recovered~ : RecoveredPool? = None,
) -> Bool {
  let args = command.split("\u0000").to_array()
  guard args is [.., ""] else { return false }
  let mask = settings.port(Lan).netmask() catch { _ => return false }
  if self.native {
    if recovered is Some(pool) {
      return args is ["/sbin/lepus", "dhcpd", ""] &&
        uplink == Some("eth1") &&
        pool.interface == "eth0" &&
        pool.address == settings.lan &&
        pool.mask == mask &&
        pool.first == settings.first &&
        pool.last == settings.last
    }
    let worker = match args {
      ["/usr/sbin/lepus-dhcpd", .. rest]
      | ["/sbin/dhcpd", .. rest]
      | ["/sbin/lepus", "dhcpd", .. rest] => rest
      _ => return false
    }
    worker
    is ["--pid-file=/run/dhcp.pid", dev, address, subnet, first, last, ""] &&
    @ports.accepts_lan(dev, uplink, virt=@roles.installed_virt()) &&
    address == settings.lan[:] &&
    subnet == mask[:] &&
    first == settings.first[:] &&
    last == settings.last[:]
  } else {
    !@ports.r3_uplink(uplink) &&
    args[0] == "/usr/sbin/dnsmasq" &&
    args.contains("--pid-file=/run/dhcp.pid") &&
    args.contains("--dhcp-leasefile=/run/leases") &&
    args.contains("--port=0") &&
    (args.contains("--interface=eth0") || args.contains("--interface=eth1")) &&
    args.contains("--dhcp-option=3,\{settings.lan}") &&
    args.contains("--dhcp-range=\{settings.first},\{settings.last},\{mask},1h")
  }
}

///|
fn LeaseSource::view(
  self : LeaseSource,
  table : CurrentLeases,
  settings : @model.Settings,
  command : String,
  epoch : UInt64,
  recovered~ : RecoveredPool? = None,
) -> WiredLeases raise {
  let available = if self.native {
    table.storage == Some(Ready) && table.pool is Some(_)
  } else {
    table.pool is None
  }
  guard available &&
    settings.problem() is None &&
    self.matches_worker(command, settings, recovered~) &&
    table.rows.length() <= 4096 &&
    table.rows.all(row => (row.timing is Some(_)) == self.native) else {
    fail("inconsistent lease source")
  }
  {
    settings,
    rows: table.rows.map(row => row.at(table.at, epoch)),
    epoch,
    sampled_at: table.at,
    valid_until: table.at + 6UL,
  }
}

///|
/// X10 keeps a previous table visible while a provider is absent. Local
/// names need stronger authority. Recheck the live owner even on a cache
/// hit and fence all I/O with the same observation revision.
async fn State::wired_leases(
  self : State,
  now : UInt64,
  seen : UInt64?,
) -> WiredLeases? {
  let source = self.leases
  let table = self.current_leases(now, names=true)
  guard table.owner is Some(owner) && table.stamp.pidfile is Some(_) else {
    fail("unavailable lease source")
  }
  let fresh = seen != Some(table.revision)
  let mut snapshot = None
  if fresh {
    let settings = self.active().settings
    let command = @fs.read_text("/proc/\{owner.pid}/cmdline")
    let recovered = if command == "/sbin/lepus\u0000dhcpd\u0000" {
      guard source.native &&
        @roles.Layout::read() == Some(NativeLan) &&
        @fs.realpath("/proc/\{owner.pid}/exe") == "/sbin/lepus" &&
        @fs.read_text("/proc/\{owner.pid}/status")
        .split("\n")
        .any(line => line == "PPid:\t1") &&
        recovered_binding(@fs.read_text(self.path(LeaseStorage)), owner)
        is Some(pool) else {
        fail("unverified supervised DHCP owner")
      }
      Some(pool)
    } else {
      None
    }
    snapshot = Some(
      source.view(table, settings, command, @env.now() / 1000UL, recovered~),
    )
    let stamp = self.lease_stamp(names=true)
    guard stamp == table.stamp else { fail("changed lease table") }
  }
  let current = self.lease_owner()
  guard current == Some(owner) && source.revision == table.revision else {
    fail("retired lease source")
  }
  snapshot
}

///|
// The cache refreshes at age five and DNS revokes at six. Starting
// another full second after each read can skip the refresh tick.
fn lease_poll_delay(ms : Int64) -> Int32 {
  1000 - (ms % 1000L).to_int()
}

///|
pub(all) enum WiredLeaseEvent {
  Refreshing
  Current(WiredLeases)
  Unavailable
}

///|
/// Subscribe independently of the dashboard. Changes invalidate the
/// complete snapshot before a replacement is read. Missing notifications
/// fall back to the X10 metadata poll and five-second full reread.
async fn State::watch_wired_leases(
  self : State,
  publish : (WiredLeaseEvent) -> Unit,
) -> Unit {
  let source = self.leases
  let hints : @async.Queue[Unit] = @async.Queue(kind=DiscardLatest(1))
  fn invalidate() {
    source.invalidate()
    publish(Refreshing)
    ignore(try! hints.try_put(()))
  }
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      for ;; {
        try {
          let watcher = @fs.Watcher(self.root, ignored_paths=path => {
            path != Record::Active.name() && !source.relevant(path)
          })
          defer watcher.close()
          source.listening(true)
          invalidate()
          for ;; {
            ignore(watcher.wait())
            invalidate()
          }
        } catch {
          err if @async.is_being_cancelled() => raise err
          _ => {
            source.listening(false)
            invalidate()
            @async.sleep(1000)
          }
        }
      }
    })
    let mut seen = None
    for ;; {
      let mut delay = 1000
      try {
        let ms = @linux.BootTime.milliseconds()
        let now = (ms / 1000L).reinterpret_as_uint64()
        if self.wired_leases(now, seen) is Some(next) {
          seen = Some(source.revision)
          publish(Current(next))
        }
        delay = lease_poll_delay(ms)
      } catch {
        err if @async.is_being_cancelled() => raise err
        _ => {
          source.current = None
          seen = None
          // A newer notification can retire a read in flight.
          if (try! hints.try_get()) is Some(_) {
            continue
          }
          publish(Unavailable)
        }
      }
      ignore(@async.with_timeout_opt(delay, () => hints.get()))
    }
  })
}

///|
/// Refreshing and Unavailable immediately revoke the previous generation. Callers
/// must also drop an observation at its boot-relative freshness limit.
pub async fn watch_wired_leases(publish : (WiredLeaseEvent) -> Unit) -> Unit {
  let reader = State("/run", profile=live.profile)
  defer publish(Unavailable)
  reader.watch_wired_leases(publish)
}
