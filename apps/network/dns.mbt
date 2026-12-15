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
/// One non-overlapping instance per LAN.
async fn start_dns(
  interface : String,
  first : String,
  last : String,
  lease_file : String,
  daemon : Daemon,
  records : Array[String],
) -> Unit {
  let args = [
    "-C",
    "/dev/null",
    "--no-resolv",
    "--no-hosts",
    "--interface=" + interface,
    "--bind-interfaces",
    "--user=nobody",
    "--group=nobody",
    ..records,
    "--dhcp-range=\{first},\{last},1h",
    "--dhcp-leasefile=" + lease_file,
    "--pid-file=" + daemon.pidfile(),
    "--log-facility=-",
  ]
  if daemon is RadioDns {
    args.push("--except-interface=lo")
  }
  @process.run("/usr/sbin/dnsmasq", args, accepted_exit_code=c => c == 0)
  |> ignore
}

///|
async fn Wired::start_lan_dns(self : Wired, s : @model.Settings) -> Unit {
  start_dns(
    self.lan,
    s.first,
    s.last,
    @router.lease_path(),
    LanDns,
    self.dns_records(),
  )
}

///|
async fn start_wireless_dns() -> Unit {
  start_dns(
    "wlan0",
    "10.43.0.20",
    "10.43.0.80",
    "/run/wlan.leases",
    RadioDns,
    lab_dns_records(),
  )
}
