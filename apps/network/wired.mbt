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
  Restore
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
  // Only the initial boot can assume fresh VirtIO ports and no daemons.
  // A replacement owner or rollback retires the previous listeners first.
  if mode is (Trial | Restore) {
    Daemon::Proxy.stop()
    self.services.stop()
    if mode is Trial && @router.lease_conflict(s) {
      fail("management address leased during admission")
    }
  }
  @fs.write_text(IP_FORWARD, "0\n")
  if mode is (Trial | Restore) {
    // A previous connected route may belong to the other port in the new
    // plan. Remove both old addresses before installing either new one.
    @async.with_task_group(group => {
      group.spawn_bg(() => self.clear_wan())
      busy(["ip", "addr", "flush", "dev", self.lan])
    })
  }
  if s.wan_mode == Dhcp {
    self.set_resolver(None, reload=false)
  } else if mode is (Trial | Restore) {
    @fs.remove(WAN_SERVERS, allow_missing=true)
  }
  start_wired(step => {
    match step {
      WanAddress =>
        match s.wan_mode {
          Static => address(self.wan, s.port(Wan).cidr())
          Dhcp => busy(["ip", "link", "set", self.wan, "up"])
        }
      LanAddress => address(self.lan, s.port(Lan).cidr())
      Policy => self.install_policy(s)
      DefaultRoute => if s.wan_mode == Static { self.set_gateway(s.gateway) }
      DhcpDns => self.start_lan_dns(s)
      Https => self.start_proxy(s)
      Forward => @fs.write_text(IP_FORWARD, "1\n")
    }
    if mode is Boot {
      println("startup \{step.milestone()}")
    }
  })
}

///|
async fn Wired::start_proxy(self : Wired, s : @model.Settings) -> Unit {
  let path = @roles.https_executable()
  guard self.services.group is Some(group) && Daemon::Proxy.pid() is None else {
    fail("HTTPS worker already running or missing its owner")
  }
  let child = @process.spawn(
    group,
    path,
    ["https", s.lan],
    stdin=Empty,
    stdout=Collect,
    no_wait=true,
    cancel_handler=@process.hard_cancel(),
  )
  defer child.stdout.close()
  errdefer @async.protect_from_cancel(() => {
    child.cancel()
    ignore(child.wait())
  })
  // Do not spend the first TLS connection on a readiness probe.
  let ready = b"https ready\n"
  @async.with_timeout(WIRED_APPLY_MS, () => {
    guard child.stdout.read_exactly(ready.length()) == ready &&
      Daemon::Proxy.pid() == Some(child.pid) else {
      fail("HTTPS worker unavailable")
    }
  })
  println("\{path} https pid=\{child.pid}")
  println("https ready")
}
