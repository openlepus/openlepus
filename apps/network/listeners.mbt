///|
fn service_layout(
  option~ : String? = @env.get_env_var("OPENLEPUS_SERVICES"),
) -> @service.Layout {
  if option is Some("split" | "dhcp" | "dns" | "native") {
    Split
  } else {
    Combined
  }
}

///|
fn daemon(
  subnet : @service.Subnet,
  role : @service.Role,
  layout : @service.Layout,
  option~ : String? = @env.get_env_var("OPENLEPUS_SERVICES"),
) -> Daemon {
  match (subnet, role, layout) {
    (subnet, Dhcp, Split) if option is Some("dhcp" | "native") =>
      NativeDhcp(subnet)
    (subnet, Dns, Split) if option is Some("dns" | "native") =>
      NativeDns(subnet)
    (Lan, Dhcp, Split) => LanDhcp
    (Radio, Dhcp, Split) => RadioDhcp
    (Lan, _, _) => LanDns
    (Radio, _, _) => RadioDns
  }
}

///|
/// The controller serializes changes. Each logical role has one latest-only
/// observation, even when one provider process serves both roles.
priv struct Listeners {
  subnet : @service.Subnet
  layout : @service.Layout
  option : String?
  dns : @service.Runtime[(@service.Subnet, @service.Role), @model.Condition]
  dhcp : @service.Runtime[(@service.Subnet, @service.Role), @model.Condition]
  mut writing : Bool
  mut group : @async.TaskGroup?
  mut channel : DnsChannel?
}

///|
fn Listeners::new(
  subnet : @service.Subnet,
  option~ : String? = @env.get_env_var("OPENLEPUS_SERVICES"),
  layout~ : @service.Layout = service_layout(option~),
) -> Listeners {
  {
    subnet,
    layout,
    option,
    writing: false,
    group: None,
    channel: None,
    dns: @service.Runtime::new((subnet, @service.Dns), accepts=_ => true).unwrap(),
    dhcp: @service.Runtime::new((subnet, @service.Dhcp), accepts=_ => true).unwrap(),
  }
}

///|
/// In the combined layout the existing DNS PID file identifies the shared
/// worker. Never stop or launch it twice.
fn Listeners::workers(self : Listeners) -> Array[@service.Role] {
  match self.layout {
    Combined => [Dns]
    Split => [Dns, Dhcp]
  }
}

///|
fn Listeners::worker(self : Listeners, role : @service.Role) -> Daemon {
  daemon(self.subnet, role, self.layout, option=self.option)
}

///|
fn Listeners::runtimes(
  self : Listeners,
  role : @service.Role,
) -> Array[@service.Runtime[(@service.Subnet, @service.Role), @model.Condition]] {
  match (self.layout, role) {
    (Combined, _) => [self.dns, self.dhcp]
    (Split, Dns) => [self.dns]
    (Split, Dhcp) => [self.dhcp]
  }
}

///|
/// Give each worker the same shutdown window, even if its peer failed.
async fn retire_workers(
  roles : Array[@service.Role],
  retire : async (@service.Role) -> Unit,
) -> Unit {
  let tasks : Array[async () -> Bool] = []
  for role in roles {
    tasks.push(() => {
      try {
        retire(role)
        true
      } catch {
        error if @async.is_being_cancelled() => raise error
        _ => false
      }
    })
  }
  let stopped = @async.with_timeout(STOP_TIMEOUT_MS, () => @async.all(tasks))
  guard stopped.all(ok => ok) else { fail("listener cleanup failed") }
}

///|
async fn Listeners::stop(self : Listeners) -> Unit {
  guard !self.writing else { fail("listener transition in progress") }
  self.writing = true
  defer {
    self.writing = false
  }
  self.dns.stop()
  self.dhcp.stop()
  self.invalidate_dns()
  retire_workers(self.workers(), role => self.retire(role))
}

///|
fn Listeners::missing(self : Listeners, role : @service.Role) -> Bool {
  match role {
    Dns => self.dns.snapshot().value == Some(Drifted)
    Dhcp => self.dhcp.snapshot().value == Some(Drifted)
  }
}

///|
/// A batch contains at most two launchers. Join each daemonization before
/// honoring cancellation. If startup fails, retire only this batch, keeping
/// a healthy peer and its lease file intact. An unverified stop is an error.
async fn Listeners::start(
  self : Listeners,
  repair~ : Bool,
  launch~ : async (@service.Role) -> Unit,
  retire~ : async (@service.Role) -> Unit,
) -> Unit {
  guard !self.writing &&
    (repair || (!self.dns.snapshot().running && !self.dhcp.snapshot().running)) else {
    fail("listener already owned")
  }
  self.writing = true
  defer {
    self.writing = false
  }
  let attempted : Array[@service.Role] = []
  errdefer @async.protect_from_cancel(() => {
    // Invalidate callbacks before waiting for the worker. A failed repair
    // still needs observation, on a fresh epoch with no authority to write.
    for role in attempted {
      for runtime in self.runtimes(role) {
        runtime.stop()
        if repair {
          runtime.start()
          ignore(@service.observe(runtime, @service.capture(runtime), None))
        }
      }
    }
    retire_workers(attempted, retire)
  })
  for role in self.workers() {
    if repair && !self.missing(role) {
      continue
    }
    for runtime in self.runtimes(role) {
      runtime.stop()
      runtime.start()
    }
    attempted.push(role)
    @async.protect_from_cancel(() => {
      @async.with_timeout(1500, () => launch(role))
    })
    @async.pause()
  }
}

///|
async fn Listeners::launch(
  self : Listeners,
  args : (@service.Role) -> Array[String] raise,
  repair~ : Bool = false,
  reservations~ : Array[@model.AddressReservation] = [],
) -> Unit {
  self.start(
    repair~,
    launch=role => {
      let worker = self.worker(role)
      if worker is (NativeDhcp(_) | NativeDns(_)) {
        self.start_provider(worker, args(role), reservations)
      } else {
        start_dns(args(role))
      }
      guard worker.pid() is Some(_) else { fail("listener did not start") }
    },
    retire=role => {
      // A failed native handshake already joined its own child. With no
      // channel, a matching PID file could belong to another generation.
      if self.worker(role) is NativeDns(_) && self.channel is None {
        return
      }
      self.retire(role)
    },
  )
}

///|
/// Commit a complete observation only for the pair that requested it.
/// A missing role in the split layout can be repaired independently.
async fn Listeners::sample(
  self : Listeners,
  read : async () -> (@model.Condition, @model.Condition),
) -> @model.Condition {
  guard !self.writing else { return Unknown }
  let dns = @service.capture(self.dns)
  let dhcp = @service.capture(self.dhcp)
  let (answer, process) = read()
  guard !@async.is_being_cancelled() &&
    !self.writing &&
    dns == @service.capture(self.dns) &&
    dhcp == @service.capture(self.dhcp) &&
    @service.observe(self.dns, dns, Some(answer)) &&
    @service.observe(self.dhcp, dhcp, Some(process)) else {
    return Unknown
  }
  match (self.layout, answer, process) {
    (Combined, _, _) => answer
    (Split, Drifted, _) | (Split, _, Drifted) => Drifted
    (Split, Ready, _) => process
    (Split, _, _) => answer
  }
}

///|
async fn Listeners::invalidate_dns(self : Listeners) -> Unit {
  if self.worker(Dns) is NativeDns(_) {
    @router.check_dns(self.subnet, None)
  }
}

///|
/// DHCP health here means the identified process exists. Only a separate
/// client's lease transaction exercises the DHCP protocol.
async fn Listeners::status(
  self : Listeners,
  address : String,
) -> @model.Condition {
  let result = self.sample(() => {
    let (dns, process) = self.worker(Dns).dns_status(address) catch {
        err if @async.is_being_cancelled() => raise err
        _ => (Unknown, Unknown)
      }
    if self.layout == Combined {
      return (dns, process)
    }
    let dhcp = self.worker(Dhcp).status() catch {
        err if @async.is_being_cancelled() => raise err
        _ => Unknown
      }
    (dns, dhcp)
  })
  if self.channel is Some(channel) &&
    !self.writing &&
    self.current(channel) &&
    self.dns.snapshot().value is Some(readiness) {
    @router.check_dns(
      self.subnet,
      Some((channel.process.pid, channel.generation, readiness)),
    )
  }
  result
}
