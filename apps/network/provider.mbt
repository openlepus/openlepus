///|
priv enum DnsOwner {
  Child(@process.Process)
  Supervised(Int32, String, Int64)
}

///|
fn DnsOwner::pid(self : DnsOwner) -> Int32 {
  match self {
    Child(process) => process.pid
    Supervised(pid, _, _) => pid
  }
}

///|
/// The caller independently checked the PID file, executable and parent.
/// Only a direct child has a wait handle in Network.
fn DnsOwner::matches(self : DnsOwner, observed : Int32?) -> Bool raise {
  guard observed == Some(self.pid()) else { return false }
  match self {
    Child(process) => process.try_wait() is None
    Supervised(_, _, _) => true
  }
}

///|
/// A direct child has private pipes. A supervised static worker has a
/// PID and a token from the last acknowledged supervisor exchange.
priv struct DnsChannel {
  owner : DnsOwner
  instance : @service.Instance
  mut generation : UInt64
  mut installed : @router.Resolvers?
  mut watch : DnsWatch
}

///|
fn Listeners::attach(self : Listeners, group : @async.TaskGroup) -> Unit {
  self.group = Some(group)
  // The group cancels and joins foreground workers before this finalizer.
  group.add_defer(() => {
    if self.channel is Some(channel) {
      if channel.owner is Child(child) {
        child.stdin.close()
        child.stdout.close()
      }
      self.channel = None
    }
    self.group = None
  })
}

///|
/// Closing the input requests an orderly stop. A suspended worker or a
/// failed control exchange cannot outlive the owner of its two pipes.
async fn DnsChannel::stop(self : DnsChannel) -> Unit {
  @async.protect_from_cancel(() => {
    guard self.owner is Child(child) else { return }
    child.stdin.close()
    defer child.stdout.close()
    if @async.with_timeout_opt(250, () => child.wait()) is None {
      child.cancel()
      ignore(child.wait())
    }
  })
}

///|
async fn Listeners::retire(self : Listeners, role : @service.Role) -> Unit {
  if role == Dhcp && self.subnet == Lan && @roles.supervised_lan() is Some(fd) {
    self.select_dhcp(fd, None)
  } else if role == Dns &&
    self.subnet == Lan &&
    @roles.supervised_lan() is Some(fd) {
    self.channel = None
    self.select_dns(fd, None)
  } else if role == Dns && self.channel is Some(channel) {
    self.channel = None
    channel.stop()
  } else {
    // A replacement owner has no pipe to the previous owner's workers.
    self.worker(role).stop()
  }
}

///|
/// The foreground provider handles only its own role. Startup requires a
/// verified readiness and a matching role, PID file and live process.
async fn Listeners::start_provider(
  self : Listeners,
  daemon : Daemon,
  binding : ListenerPlan,
) -> Unit {
  guard self.group is Some(group) else { fail("invalid foreground worker") }
  if daemon is Dhcpd(Lan) &&
    binding is NativeDhcp(Lan, pool) &&
    @roles.supervised_lan() is Some(fd) {
    return self.select_dhcp(fd, Some(pool))
  }
  if daemon is Dnsd(Lan) &&
    binding is NativeDns(dns) &&
    @roles.supervised_lan() is Some(fd) {
    return self.select_dns(fd, Some(dns))
  }
  let args = binding.arguments(daemon)
  let extra_env = binding.environment()
  let dns = daemon is Dnsd(_)
  // A failed worker can already have been reaped by the controller group.
  // Finish its cleanup before reusing the role for a scoped repair.
  if dns && self.channel is Some(previous) {
    self.channel = None
    previous.stop()
  }
  let (path, prefix) = daemon.entry(shared=shared_workers())
  let resolvers = if binding is NativeDns({ resolver: FromLease, .. }) {
    Some(self.desired)
  } else {
    None
  }
  let child = daemon.start_foreground(
    group,
    path,
    prefix + args,
    extra_env~,
    resolvers?,
  )
  if dns {
    self.channel = Some({
      owner: Child(child),
      instance: @service.capture(self.dns),
      generation: 1UL,
      installed: resolvers,
      watch: Starting,
    })
  }
}

///|
fn Listeners::current(self : Listeners, channel : DnsChannel) -> Bool {
  self.channel is Some(active) &&
  physical_equal(active, channel) &&
  self.dns.snapshot().running &&
  channel.instance == @service.capture(self.dns)
}

///|
/// A WAN change updates desired state first. A failed or missed reload must
/// not invalidate the WAN lease or leave an old resolver serving requests.
/// A targeted repair verifies the latest pair before acknowledging startup.
async fn Listeners::reload_dns(self : Listeners) -> Unit {
  guard self.subnet == Lan else { return }
  let daemon = self.worker(Dns)
  guard daemon is Dnsd(Lan) else {
    ignore(daemon.signal(Reload))
    return
  }
  self.reload_channel(() => daemon.pid())
}

///|
async fn send_reload(child : @process.Process, frame : Bytes) -> Unit {
  child.stdin.write(frame)
}

///|
async fn Listeners::reload_channel(
  self : Listeners,
  identify : async () -> Int32?,
  send~ : async (@process.Process, Bytes) -> Unit = send_reload,
) -> Unit {
  guard !self.writing &&
    self.channel is Some(channel) &&
    channel.installed is Some(_) &&
    self.current(channel) else {
    return
  }
  self.writing = true
  defer {
    self.writing = false
  }
  // Cancellation can interrupt the read after the worker received a full
  // command. Never treat its delayed reply as the next acknowledgement.
  let mut confirmed = false
  defer @async.protect_from_cancel(() => {
    if !confirmed && self.current(channel) {
      self.channel = None
      channel.stop()
    }
  })
  self.invalidate_dns()
  guard channel.owner is Child(child) else { return }
  let desired = self.desired
  @async.with_timeout(750, () => {
    guard child.try_wait() is None &&
      identify() == Some(child.pid) &&
      self.current(channel) else {
      fail("DNS worker unavailable")
    }
    let frame = desired.encode(channel.generation + 1UL)
    send(child, frame)
    guard child.stdout.read_exactly(@router.RESOLVER_FRAME) == frame &&
      self.desired == desired &&
      child.try_wait() is None &&
      self.current(channel) else {
      fail("DNS reload unconfirmed")
    }
  }) catch {
    err if @async.is_being_cancelled() => raise err
    _ => return
  }
  channel.installed = Some(desired)
  channel.generation += 1UL
  channel.watch = Starting
  confirmed = true
}

///|
priv enum ListenerPlan {
  NativeDhcp(@service.Subnet, @roles.DhcpPlan)
  NativeDns(@roles.DnsPlan)
  Reference(Array[String])
}

///|
/// Keep the existing process ABI at the launch boundary.
fn ListenerPlan::arguments(
  self : ListenerPlan,
  worker : Daemon,
) -> Array[String] raise {
  match (self, worker) {
    (NativeDhcp(scope, pool), Dhcpd(subnet)) if scope == subnet =>
      [
        "--pid-file=" + worker.pidfile(),
        pool.interface,
        pool.address,
        pool.mask,
        pool.first,
        pool.last,
      ]
    (NativeDns(dns), Dnsd(subnet)) if dns.subnet == subnet => dns.arguments()
    (Reference(args), LanDhcp | LanDns | RadioDhcp | RadioDns) => args
    _ => fail("listener binding mismatch")
  }
}

///|
fn ListenerPlan::environment(self : ListenerPlan) -> Map[String, String] raise {
  match self {
    NativeDhcp(_, pool) =>
      // An empty list is explicit. Missing data must never open the pool.
      Map::from_array([
        ("OPENLEPUS_LAN", pool.interface),
        ("OPENLEPUS_RESERVATIONS", @json.to_json(pool.reservations).stringify()),
      ])
    NativeDns(dns) => Map::from_array([("OPENLEPUS_LAN", dns.interface)])
    Reference(_) => fail("expected native listener")
  }
}

///|
/// The listener transaction owns the deadline. A cancelled transaction can
/// leave a reply queued, so accept only this session's current generation.
async fn Listeners::select_dhcp(
  self : Listeners,
  fd : Int32,
  plan : @roles.DhcpPlan?,
) -> Unit {
  self.supervisor.acquire()
  defer self.supervisor.release()
  self.dhcp_generation += 1L
  let generation = self.dhcp_generation
  let request : @roles.NativeMessage = match plan {
    Some(pool) => Apply(generation, pool)
    None => Disable(generation)
  }
  guard request.send(fd) else { fail("DHCP supervisor busy") }
  for ;; {
    match @roles.NativeMessage::receive(fd) {
      Idle => @async.sleep(10)
      Endpoint(_, _, Ready(_)) => continue
      Resolved(g, _, _) | DisableDns(g) if g <= self.dns_generation => continue
      Observed(g, _) if g < generation => continue
      Observed(g, pid) if g == generation => {
        if plan is Some(_) {
          guard pid > 1 && Daemon::Dhcpd(Lan).pid() == Some(pid) else {
            fail("unexpected DHCP worker")
          }
        } else if pid != 0 {
          fail("DHCP worker still active")
        }
        return
      }
      _ => fail("invalid DHCP supervisor reply")
    }
  }
}

///|
/// Serialize the two stop requests on the controller socket. Cancellation
/// can leave either role's previous reply in the receive queue.
async fn Listeners::select_dns(
  self : Listeners,
  fd : Int32,
  plan : @roles.DnsPlan?,
  refresh~ : DnsChannel? = None,
) -> Unit {
  self.supervisor.acquire()
  defer self.supervisor.release()
  self.dns_generation += 1L
  let g = self.dns_generation
  let (request, expected) : (@roles.NativeMessage, String?) = match
    (plan, refresh) {
    (Some({ resolver: Static(ip), .. } as binding), None) =>
      (Serve(g, binding), Some(ip))
    (None, Some({ owner: Supervised(_, ip, _), .. })) =>
      (SnapshotDns(g), Some(ip))
    (None, None) => (DisableDns(g), None)
    _ => fail("unsupported supervised DNS binding")
  }
  guard request.send(fd) else { fail("DNS supervisor busy") }
  for ;; {
    match @roles.NativeMessage::receive(fd) {
      Idle => @async.sleep(10)
      Endpoint(_, _, Ready(_)) => continue
      Observed(n, _) if n <= self.dhcp_generation => continue
      Resolved(n, _, _) | DisableDns(n) if n < g => continue
      DisableDns(n) if n == g && expected is None => return
      Resolved(n, pid, actual) if n == g => {
        guard expected is Some(ip) &&
          actual == @roles.ResolverSnapshot::fixed(ip) else {
          fail("unexpected installed resolver state")
        }
        guard Daemon::Dnsd(Lan).pid() == Some(pid) else {
          fail("unexpected DNS worker")
        }
        if refresh is Some(old) && (!self.current(old) || self.writing) {
          return
        }
        self.channel = Some({
          owner: Supervised(pid, ip, g),
          instance: @service.capture(self.dns),
          generation: 1UL,
          installed: None,
          watch: Starting,
        })
        return
      }
      _ => fail("invalid DNS supervisor reply")
    }
  }
}
