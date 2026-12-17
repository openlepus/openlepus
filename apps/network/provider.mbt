///|
/// Both ends of this control exchange belong to one foreground DNS worker.
/// No path lookup can redirect a delayed acknowledgement to a new child.
priv struct DnsChannel {
  process : @process.Process
  instance : @service.Instance
  lease : Bool
  mut generation : UInt64
}

///|
fn Listeners::attach(self : Listeners, group : @async.TaskGroup) -> Unit {
  self.group = Some(group)
  // The group cancels and joins foreground workers before this finalizer.
  group.add_defer(() => {
    if self.channel is Some(channel) {
      channel.process.stdin.close()
      channel.process.stdout.close()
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
    let child = self.process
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
  if role == Dns && self.channel is Some(channel) {
    self.channel = None
    channel.stop()
  } else {
    // A replacement owner has no pipe to the previous owner's workers.
    self.worker(role).stop()
  }
}

///|
/// The foreground provider handles only its own role. Startup requires a
/// readiness byte and a matching role, PID file and live process.
async fn Listeners::start_provider(
  self : Listeners,
  daemon : Daemon,
  args : Array[String],
  reservations : Array[@model.AddressReservation],
) -> Unit {
  guard self.group is Some(group) && args is [_, lan, _, _, source, _] else {
    fail("invalid foreground worker")
  }
  let dns = daemon is NativeDns(_)
  // A failed worker can already have been reaped by the controller group.
  // Finish its cleanup before reusing the role for a scoped repair.
  if dns && self.channel is Some(previous) {
    self.channel = None
    previous.stop()
  }
  let (path, prefix) = daemon.entry(shared=shared_workers())
  // The DHCP worker requires an explicit list, even when empty. Its
  // readiness byte verifies socket ownership, not durable lease recovery.
  let extra_env = Map::from_array([("OPENLEPUS_LAN", lan)])
  if daemon is NativeDhcp(_) {
    guard daemon is NativeDhcp(Lan) || reservations.is_empty() else {
      fail("unexpected radio reservations")
    }
    extra_env["OPENLEPUS_RESERVATIONS"] = @json.to_json(reservations).stringify()
  }
  let child = @process.spawn(
    group,
    path,
    prefix + args,
    extra_env~,
    stdin=if dns { FeedFromParent } else { Empty },
    stdout=Collect,
    no_wait=true,
    cancel_handler=@process.hard_cancel(),
  )
  errdefer @async.protect_from_cancel(() => {
    if dns {
      child.stdin.close()
    }
    defer child.stdout.close()
    child.cancel()
    ignore(child.wait())
  })
  guard child.stdout.read_exactly(1) == b"1" && daemon.pid() == Some(child.pid) else {
    fail("foreground provider unavailable")
  }
  if dns {
    self.channel = Some({
      process: child,
      instance: @service.capture(self.dns),
      lease: source == "lease",
      generation: 1UL,
    })
  } else {
    child.stdout.close()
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
/// A WAN change updates the snapshot first. A failed or missed reload must
/// not invalidate the WAN lease or leave an old resolver serving requests.
/// A targeted repair reads the latest snapshot before acknowledging startup.
async fn Listeners::reload_dns(self : Listeners) -> Unit {
  guard self.subnet == Lan else { return }
  let daemon = self.worker(Dns)
  guard daemon is NativeDns(Lan) else {
    ignore(daemon.signal(Reload))
    return
  }
  self.reload_channel(() => daemon.pid())
}

///|
async fn Listeners::reload_channel(
  self : Listeners,
  identify : async () -> Int32?,
) -> Unit {
  guard !self.writing &&
    self.channel is Some(channel) &&
    channel.lease &&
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
  let child = channel.process
  @async.with_timeout(750, () => {
    guard child.try_wait() is None &&
      identify() == Some(child.pid) &&
      self.current(channel) else {
      fail("DNS worker unavailable")
    }
    child.stdin.write(b"reload\n")
    guard child.stdout.read_exactly(1) == b"1" &&
      child.try_wait() is None &&
      self.current(channel) else {
      fail("DNS reload unconfirmed")
    }
  }) catch {
    err if @async.is_being_cancelled() => raise err
    _ => return
  }
  // The worker replaces its entire set before returning each ACK. The
  // channel is retired on any ambiguity, so both generations stay in step.
  channel.generation += 1UL
  confirmed = true
}
