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
async fn activate(
  wan : String,
  lan : String,
  s : @model.Settings,
  boot~ : Bool = false,
) -> Unit {
  guard s.problem() is None else { fail("invalid settings") }
  // PID 1 starts this owner once, with fresh VirtIO ports and no daemons.
  // A replacement or rollback must first retire the previous owners.
  if !boot {
    Daemon::Proxy.stop()
    Daemon::LanDns.stop()
  }
  @fs.write_text(IP_FORWARD, "0\n")
  async fn configure(dev : String, ip : String) -> Unit {
    if !boot {
      busy(["ip", "addr", "flush", "dev", dev])
    }
    address(dev, ip + "/24")
  }
  start_wired(step => {
    match step {
      WanAddress => configure(wan, s.wan)
      LanAddress => configure(lan, s.lan)
      Policy => install_policy(wan, lan, s)
      DefaultRoute =>
        busy(["ip", "route", "replace", "default", "via", s.gateway])
      DhcpDns => start_lan_dns(lan, s)
      Https => start_proxy(s)
      Forward => @fs.write_text(IP_FORWARD, "1\n")
    }
    if boot {
      println("startup \{step.milestone()}")
    }
  })
}

///|
async fn start_proxy(s : @model.Settings) -> Unit {
  @fs.write_text("/run/admin-listen.conf", "listen \{s.lan}:443 ssl;\n")
  @process.run("/usr/sbin/nginx", ["-e", "stderr", "-c", "/etc/admin.conf"], accepted_exit_code=c => {
    c == 0
  })
  |> ignore
}
