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
    (subnet, Dhcp, Split) if option is Some("dhcp" | "native") => Dhcpd(subnet)
    (subnet, Dns, Split) if option is Some("dns" | "native") => Dnsd(subnet)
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
  supervisor : @async.Mutex
  mut dns_generation : Int64
  mut dhcp_generation : Int64
  mut writing : Bool
  mut group : @async.TaskGroup?
  mut channel : DnsChannel?
  mut desired : @router.Resolvers
  mut replacement : Replacement?
}

///|
/// A failed replacement remains bound to its original instance. Until an
/// exact retirement succeeds, no retry may launch a new worker.
priv struct Replacement {
  instance : @service.Instance
  mut retired : Bool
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
    supervisor: @async.Mutex(),
    dns_generation: 0L,
    dhcp_generation: 0L,
    writing: false,
    group: None,
    channel: None,
    desired: { primary: None, alternate: None, },
    replacement: None,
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
async fn Listeners::stop(self : Listeners, retain_lan~ : Bool = false) -> Unit {
  guard !self.writing else { fail("listener transition in progress") }
  self.writing = true
  defer {
    self.writing = false
  }
  self.dns.stop()
  self.dhcp.stop()
  self.invalidate_dns()
  retire_workers(self.workers(), role => {
    if !(retain_lan && self.subnet == Lan && @roles.supervised_lan() is Some(_)) {
      self.retire(role)
    }
  })
  self.replacement = None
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
/// A replacement token is local to this controller instance: its caller must
/// authenticate the request, verify the owner generation, and serialize it
/// with trials and shutdown before using this internal operation.
async fn Listeners::start(
  self : Listeners,
  repair~ : Bool,
  replace~ : @service.Instance? = None,
  retry~ : @service.Instance? = None,
  invalidate~ : async (@service.Role) -> Unit = _ => (),
  retire_existing~ : (async (@service.Role) -> Unit)? = None,
  launch~ : async (@service.Role) -> Unit,
  retire~ : async (@service.Role) -> Unit,
) -> Unit {
  guard replace is None || retry is None else {
    fail("conflicting replacement requests")
  }
  let replacing = match (replace, retry) {
    (None, Some(instance)) => {
      guard self.replacement is Some(pending) &&
        pending.instance == instance &&
        pending.retired &&
        retire_existing is Some(_) else {
        fail("listener replacement retry rejected")
      }
      Some(instance.role)
    }
    (None, None) => None
    (Some(instance), None) => {
      let runtime = match instance.role {
        Dns => self.dns
        Dhcp => self.dhcp
      }
      guard !repair &&
        self.replacement is None &&
        self.layout == Split &&
        runtime.snapshot().running &&
        @service.capture(runtime) == instance &&
        retire_existing is Some(_) else {
        fail("listener replacement rejected")
      }
      Some(instance.role)
    }
    (Some(_), Some(_)) => fail("conflicting replacement requests")
  }
  guard retry is None || !repair else { fail("invalid replacement retry") }
  guard !self.writing &&
    (
      repair ||
      replacing is Some(_) ||
      (
        self.replacement is None &&
        !self.dns.snapshot().running &&
        !self.dhcp.snapshot().running
      )
    ) else {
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
    if replacing is Some(_) &&
      attempted.length() > 0 &&
      self.replacement is Some(pending) {
      // A partially started worker is uncertain until cleanup completes.
      pending.retired = false
    }
    retire_workers(attempted, retire)
    if replacing is Some(_) &&
      attempted.length() > 0 &&
      self.replacement is Some(pending) {
      pending.retired = true
    }
  })
  if replacing is Some(role) && retire_existing is Some(stop) {
    // Invalidate old callbacks before awaiting the exact old worker. If its
    // exit cannot be verified, do not start a competing provider.
    for runtime in self.runtimes(role) {
      runtime.stop()
    }
    if replace is Some(instance) {
      self.replacement = Some({ instance, retired: false, })
    }
    guard self.replacement is Some(pending) else {
      fail("missing replacement state")
    }
    if !pending.retired {
      @async.protect_from_cancel(() => {
        invalidate(role)
        retire_workers([role], stop)
        pending.retired = true
      })
    }
  }
  for role in self.workers() {
    if replacing is Some(selected) && role != selected {
      continue
    }
    // PID 1 retries its own child. A repair observation must not reset
    // the supervisor's backoff or launch a competing instance.
    if repair && self.subnet == Lan && @roles.supervised_lan() is Some(_) {
      continue
    }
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
  if replacing is Some(_) {
    self.replacement = None
  }
}

///|
async fn Listeners::launch(
  self : Listeners,
  plan : (@service.Role) -> ListenerPlan raise,
  repair~ : Bool = false,
  replace~ : @service.Instance? = None,
  retry~ : @service.Instance? = None,
  check_pool~ : @model.Settings? = None,
) -> Unit {
  self.start(
    repair~,
    replace~,
    retry~,
    invalidate=role => if role == Dns { self.invalidate_dns() },
    retire_existing=Some(role => self.retire(role)),
    launch=role => {
      let worker = self.worker(role)
      // The previous DHCP writer has stopped. Recheck leases granted
      // between admission and retirement before installing a trial.
      if check_pool is Some(settings) && @router.lease_conflict(settings) {
        fail("management address leased during admission")
      }
      let binding = plan(role)
      if binding is Reference(_) {
        start_dns(binding.arguments(worker))
      } else {
        self.start_provider(worker, binding)
      }
      guard worker.pid() is Some(_) else { fail("listener did not start") }
    },
    retire=role => {
      // A failed native handshake already joined its own child. With no
      // channel, a matching PID file could belong to another generation.
      if self.worker(role) is Dnsd(_) &&
        self.channel is None &&
        @roles.supervised_lan() is None {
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
  if self.worker(Dns) is Dnsd(_) {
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
    let (dns, process) = self.dns_status(address) catch {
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
      Some((channel.owner.pid(), channel.generation, readiness)),
    )
  }
  result
}
