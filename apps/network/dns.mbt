///|
fn lab_dns_records() -> Array[String] {
  ["--host-record=origin.test,192.0.2.1", "--local=/test/"]
}

///|
fn Wired::dns_records(self : Wired) -> Array[String] {
  match self.fixture {
    Some(lab) => (lab.dns_records)()
    None => []
  }
}

///|
fn Daemon::dns_marker(self : Daemon) -> String {
  if self is RadioDns {
    "wireless"
  } else {
    "wired"
  }
}

///|
/// RFC 2132 options 1, 3 and 6. Supply the mask on the range so dnsmasq
/// emits its subnet mask before the router option. The upstream resolver
/// is private to the forwarding daemon, never a client DNS option.
fn dns_args(
  interface : String,
  port : @model.IPv4Interface,
  first : String,
  last : String,
  lease_file : String,
  daemon : Daemon,
  records : Array[String],
) -> Array[String] raise {
  let mask = port.netmask()
  let args = [
    "-C",
    "/dev/null",
    "--no-resolv",
    "--no-hosts",
    "--txt-record=ready.openlepus.test," + daemon.dns_marker(),
    "--interface=" + interface,
    "--bind-interfaces",
    "--user=nobody",
    "--group=nobody",
    ..records,
    "--dhcp-range=\{first},\{last},\{mask},1h",
    "--dhcp-option=3,\{port.address}",
    "--dhcp-option=6,\{port.address}",
    "--dhcp-leasefile=" + lease_file,
    "--pid-file=" + daemon.pidfile(),
    "--log-facility=-",
  ]
  if daemon is RadioDns {
    args.push("--except-interface=lo")
  }
  args
}

///|
async fn start_dns(args : Array[String]) -> Unit {
  @process.run("/usr/sbin/dnsmasq", args, accepted_exit_code=c => c == 0)
  |> ignore
}

///|
fn Wired::lan_dns_args(
  self : Wired,
  s : @model.Settings,
) -> Array[String] raise {
  let upstream = match s.wan_mode {
    Static => "--server=\{s.resolver}@\{self.wan}"
    Dhcp => "--servers-file=" + WAN_SERVERS
  }
  dns_args(
    self.lan,
    s.port(Lan),
    s.first,
    s.last,
    @router.lease_path(),
    LanDns,
    [upstream, ..self.dns_records()],
  )
}

///|
const WAN_SERVERS = "/run/wan.servers"

///|
/// A reload reads only this file and clears cached answers. Do not restart
/// DHCP, alter the station resolver, or reload on a time-only renewal.
async fn Wired::set_resolver(
  self : Wired,
  resolver : String?,
  reload~ : Bool,
) -> Unit {
  let content = match resolver {
    Some(ip) => "server=\{ip}@\{self.wan}\n"
    None => ""
  }
  let tmp = WAN_SERVERS + ".tmp"
  @fs.write_text(tmp, content, permission=0o644)
  @fs.rename(tmp, WAN_SERVERS)
  if reload && Daemon::LanDns.pid() is Some(pid) {
    busy(["kill", "-1", pid])
  }
}

///|
async fn Wired::start_lan_dns(self : Wired, s : @model.Settings) -> Unit {
  start_dns(self.lan_dns_args(s))
}

///|
async fn start_wireless_dns() -> Unit {
  start_dns(
    dns_args(
      "wlan0",
      lab_wireless,
      "10.43.0.20",
      "10.43.0.80",
      "/run/wlan.leases",
      RadioDns,
      lab_dns_records(),
    ),
  )
}

///|
/// The subnet was not checked while its interface was down. Re-establish
/// this prerequisite during activation, outside the periodic repair count.
async fn resume_wireless_dns() -> Unit {
  let current = Daemon::RadioDns.dns_status(lab_wireless.address)
  if current == Ready {
    return
  }
  guard current == Drifted else { fail("wireless DNS unavailable") }
  start_wireless_dns()
  guard Daemon::RadioDns.dns_status(lab_wireless.address) == Ready else {
    fail("wireless DNS not ready")
  }
}
