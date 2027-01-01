///|
priv enum DnsOwner {
  Child(@process.Process)
  Supervised(Int32, @service.Resolver, Int64)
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
/// A direct child has private pipes. A supervised worker has a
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
    self.select_dns(fd, Stop)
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
    // Keep the pilot static until WAN takeover and time sources are admitted together.
    guard dns.resolver is Static(_) else {
      fail("unsupported supervised DNS binding")
    }
    return self.select_dns(fd, Start(dns))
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
  if channel.owner is Supervised(_, FromLease, _) {
    guard @roles.supervised_lan() is Some(fd) else { return }
    self.invalidate_dns()
    @async.with_timeout(750, () => {
      self.select_dns(fd, Update(channel), identify~)
    }) catch {
      err if @async.is_being_cancelled() => raise err
      _ => ()
    }
    return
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
priv enum DnsRequest {
  Start(@roles.DnsPlan)
  Stop
  Refresh(DnsChannel)
  Update(DnsChannel)
}

///|
/// The caller holds the shared controller lock through the entire exchange.
/// Cancellation can leave an older reply in the queue.
async fn Listeners::exchange_dns(
  self : Listeners,
  fd : Int32,
  request : @roles.NativeMessage,
  identify : async () -> Int32?,
) -> (Int32, @roles.ResolverSnapshot)? {
  let g = self.dns_generation
  guard request.send(fd) else { fail("DNS supervisor busy") }
  for ;; {
    match @roles.NativeMessage::receive(fd) {
      Idle => @async.sleep(10)
      Endpoint(_, _, Ready(_)) => continue
      Observed(n, _) if n <= self.dhcp_generation => continue
      Resolved(n, _, _) | DisableDns(n) if n < g => continue
      DisableDns(n) if n == g && request is DisableDns(_) => return None
      Resolved(n, pid, actual) if n == g && !(request is DisableDns(_)) => {
        guard identify() == Some(pid) else { fail("unexpected DNS worker") }
        return Some((pid, actual))
      }
      _ => fail("invalid DNS supervisor reply")
    }
  }
}

///|
async fn Listeners::select_dns(
  self : Listeners,
  fd : Int32,
  action : DnsRequest,
  identify~ : async () -> Int32? = () => Daemon::Dnsd(Lan).pid(),
) -> Unit {
  self.supervisor.acquire()
  defer self.supervisor.release()
  let desired = self.desired
  let (source, pid, actual, token) = match action {
    Stop => {
      self.dns_generation += 1L
      ignore(self.exchange_dns(fd, DisableDns(self.dns_generation), identify))
      return
    }
    Update(old) => {
      guard self.current(old) &&
        old.owner is Supervised(pid, FromLease, token) &&
        old.installed is Some(pair) &&
        pair != desired else {
        return
      }
      // A cancelled write may already have replaced the cache. Reconcile
      // from the next inspection even if the desired pair changes back.
      old.installed = None
      (
        @service.Resolver::FromLease,
        pid,
        @roles.ResolverSnapshot::{ generation: old.generation, pair, },
        token,
      )
    }
    Start(_) | Refresh(_) => {
      let g = self.dns_generation + 1L
      let (source, request) = if action is Start(plan) {
        (plan.resolver, @roles.NativeMessage::Serve(g, plan))
      } else {
        guard action is Refresh(old) &&
          self.current(old) &&
          old.owner is Supervised(_, source, _) else {
          return
        }
        old.installed = None
        (source, @roles.NativeMessage::SnapshotDns(g))
      }
      self.dns_generation = g
      guard self.exchange_dns(fd, request, identify) is Some((pid, actual)) else {
        fail("missing DNS readback")
      }
      (source, pid, actual, g)
    }
  }
  // A replacement worker starts withdrawn. Reinstall the current lease only
  // after verifying its PID and its own cache generation.
  let snapshot = match source {
    Static(ip) if actual == @roles.ResolverSnapshot::fixed(ip) => actual
    FromLease => {
      guard !(action is Start(_) && actual.pair.primary is Some(_)) else {
        fail("unexpected inherited lease")
      }
      if actual.pair == desired {
        actual
      } else {
        guard identify() == Some(pid) && self.desired == desired else {
          fail("DNS worker unavailable")
        }
        if action is (Refresh(old) | Update(old)) && !self.current(old) {
          return
        }
        let next : @roles.ResolverSnapshot = {
          generation: actual.generation + 1UL,
          pair: desired,
        }
        self.dns_generation += 1L
        let request = @roles.NativeMessage::InstallDns(
          self.dns_generation,
          token,
          pid,
          next,
        )
        guard self.exchange_dns(fd, request, identify) == Some((pid, next)) else {
          fail("DNS reload unconfirmed")
        }
        next
      }
    }
    _ => fail("unexpected installed resolver state")
  }
  if action is (Refresh(old) | Update(old)) && !self.current(old) {
    return
  }
  guard source != FromLease || self.desired == desired else {
    fail("obsolete DNS lease")
  }
  self.channel = Some({
    owner: Supervised(pid, source, self.dns_generation),
    instance: @service.capture(self.dns),
    generation: snapshot.generation,
    installed: if source == FromLease {
      Some(snapshot.pair)
    } else {
      None
    },
    watch: Starting,
  })
}
