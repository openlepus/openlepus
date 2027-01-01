///|
priv enum WiredStep {
  WanAddress
  LanAddress
  Policy
  DefaultRoute
  DhcpDns
  Https
  Forward
}

///|
fn WiredStep::milestone(self : WiredStep) -> String {
  match self {
    WanAddress => "wan"
    LanAddress => "lan"
    Policy => "policy"
    DefaultRoute => "route"
    DhcpDns => "dhcp-dns"
    Https => "https"
    Forward => "forwarding-enabled"
  }
}

///|
/// The two local listeners require the LAN and its input policy. Only
/// forwarding needs the WAN route too. Join every required task before
/// publishing the active configuration or starting the trial deadline.
async fn start_wired(run : async (WiredStep) -> Unit) -> Unit {
  @async.with_task_group(group => {
    let route = group.spawn(() => {
      run(WanAddress)
      run(DefaultRoute)
    })
    let lan = group.spawn(() => run(LanAddress))
    run(Policy)
    lan.wait()
    group.spawn_bg(() => run(DhcpDns))
    group.spawn_bg(() => run(Https))
    route.wait()
    run(Forward)
  })
}

///|
priv enum Activation {
  Boot
  Trial
  Retain
  Restore
}

///|
async fn Wired::retains(
  self : Wired,
  s : @model.Settings,
  repair_forwarding~ : Bool = false,
) -> Bool {
  // Reuse a static path only after observing its current effective state.
  if s.wan_mode == Static &&
    s.problem(wireless=self.wireless_subnet()) is None &&
    @netlink.static_ports_match(
      self.wan,
      s.port(Wan),
      self.lan,
      s.port(Lan),
      s.gateway,
    ) {
    if repair_forwarding {
      // Only the confirmed owner can repair before attaching listeners.
      // Activation reads the installed state again before publishing ready.
      self.enable_forwarding(s)
      true
    } else {
      self.forwarding_status(s) == Ready
    }
  } else {
    false
  }
}

///|
async fn Wired::replace_pool(
  self : Wired,
  settings : @model.Settings,
  mode : Activation,
) -> Bool {
  let services = self.services
  guard services.worker(Dhcp) is Dhcpd(Lan) &&
    services.worker(Dns) is Dnsd(Lan) &&
    services.replacement is None &&
    services.dhcp.snapshot().running &&
    services.dns.snapshot().running &&
    self.retains(settings) else {
    return false
  }
  services.launch(
    role => self.lan_plan(settings, role~),
    replace=Some(@service.capture(services.dhcp)),
    check_pool=if mode is Trial { Some(settings) } else { None },
  )
  true
}

///|
async fn Wired::activate(
  self : Wired,
  s : @model.Settings,
  mode : Activation,
) -> Unit {
  guard s.problem(wireless=self.wireless_subnet()) is None else {
    fail("invalid settings")
  }
  let retained = mode is Retain
  // A replacement owner or rollback retires the previous listeners first.
  if mode is (Trial | Restore | Retain) {
    if @roles.supervised_lan() is Some(fd) {
      if !retained {
        self.endpoint(fd, Https, Stop)
        self.endpoint(fd, Clock, Stop)
      }
    } else {
      Daemon::Httpd.stop()
      Daemon::Ntpd.stop()
      self.close_clock()
    }
    self.services.stop(retain_lan=retained)
    if mode is Trial && @router.lease_conflict(s) {
      fail("management address leased during admission")
    }
  }
  if !retained {
    @fs.write_text(IP_FORWARD, "0\n")
  }
  if !retained && mode is (Trial | Restore | Retain) {
    // A previous connected route may belong to the other port in the new
    // plan. Remove both old addresses before installing either new one.
    @async.with_task_group(group => {
      group.spawn_bg(() => self.clear_wan())
      @netlink.clear_ipv4(self.lan)
    })
  }
  self.time_sources = []
  self.time_pending = false
  if s.wan_mode == Dhcp {
    self.set_resolver(None, reload=false)
  } else if mode is (Trial | Restore | Retain) {
    if self.services.worker(Dns) is Dnsd(_) {
      self.services.desired = { primary: None, alternate: None, }
    } else {
      @fs.remove(WAN_SERVERS, allow_missing=true)
    }
  }
  start_wired(step => {
    match step {
      WanAddress | LanAddress | Policy | DefaultRoute if retained => ()
      Forward if retained => {
        guard self.forwarding_status(s) == Ready else {
          fail("lost forwarding during takeover")
        }
        if s.wan_mode == Static {
          println("retained static forwarding")
        } else {
          println("retained LAN during WAN discovery")
        }
      }
      WanAddress =>
        match s.wan_mode {
          Static => @netlink.configure_ipv4(self.wan, s.port(Wan))
          Dhcp => @netlink.bring_up(self.wan)
        }
      LanAddress => @netlink.configure_ipv4(self.lan, s.port(Lan))
      Policy => self.install_policy(s)
      DefaultRoute => if s.wan_mode == Static { self.set_gateway(s.gateway) }
      DhcpDns => self.start_lan_dns(s)
      Https => self.start_httpd(s)
      Forward => self.activate_forwarding(s)
    }
    if mode is Boot {
      println("startup \{step.milestone()}")
    }
  })
  // Time synchronization is not a prerequisite for first wired access. A
  // failed clock owner must not block management, forwarding or recovery.
  self.start_ntp(s) catch {
    err if @async.is_being_cancelled() => raise err
    _ => println("ntpd unavailable")
  }
}

///|
async fn Wired::start_httpd(self : Wired, s : @model.Settings) -> Unit {
  if @roles.supervised_lan() is Some(fd) {
    self.endpoint(fd, Https, Start(s.lan))
    println("https ready")
    return
  }
  let path = @roles.httpd_executable()
  guard self.services.group is Some(group) && Daemon::Httpd.pid() is None else {
    fail("HTTPS worker already running or missing its owner")
  }
  // Do not spend the first TLS connection on a readiness probe.
  let child = @async.with_timeout(WIRED_APPLY_MS, () => {
    Daemon::Httpd.start_foreground(
      group,
      path,
      if path == "/sbin/httpd" {
        [s.lan]
      } else {
        [@roles.HTTPD, s.lan]
      },
    )
  })
  self.https.started(child)
  println("\{path} httpd pid=\{child.pid}")
  println("https ready")
}

///|
/// Ordinary images only observe WAN time sources.
async fn Wired::start_ntp(self : Wired, s : @model.Settings) -> Unit {
  if @roles.supervised_lan() is Some(fd) {
    return self.endpoint(fd, Clock, Start(s.lan))
  }
  guard self.services.group is Some(group) && Daemon::Ntpd.pid() is None else {
    fail("NTP worker already running or missing its owner")
  }
  let (path, prefix) = Daemon::Ntpd.entry(shared=shared_workers())
  let child = @async.with_timeout(WIRED_APPLY_MS, () => {
    Daemon::Ntpd.start_foreground(
      group,
      path,
      prefix + ["--pid-file=/run/ntp.pid", s.lan, "-"],
      extra_env=Map::from_array([
        ("OPENLEPUS_LAN", self.lan),
        ("OPENLEPUS_WAN", self.wan),
      ]),
    )
  })
  self.close_clock()
  errdefer {
    child.stdin.close()
    child.stdout.close()
    child.cancel()
  }
  self.install_time(child)
  self.ntp.started(child)
  println("\{path} ntpd pid=\{child.pid}")
}
