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
  if self is (RadioDns | NativeDns(Radio)) {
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
  intent : @service.Intent,
  layout : @service.Layout,
  role : @service.Role,
  interface~ : String,
  lease_file~ : String,
  records~ : Array[String],
  reservations~ : Array[@model.AddressReservation] = [],
  wan? : String,
  option~ : String? = @env.get_env_var("OPENLEPUS_SERVICES"),
) -> Array[String] raise {
  let daemon = daemon(intent.subnet, role, layout, option~)
  if daemon is NativeDns(_) {
    let source = match intent.resolver {
      LocalOnly => "local"
      FromLease => "lease"
      Static(ip) => ip
    }
    return [
      "--pid-file=" + daemon.pidfile(),
      interface,
      intent.address,
      if records.is_empty() {
        "board"
      } else {
        "lab"
      },
      source,
      wan.unwrap_or("-"),
    ]
  }
  if daemon is NativeDhcp(_) {
    return [
      "--pid-file=" + daemon.pidfile(),
      interface,
      intent.address,
      intent.mask,
      intent.first,
      intent.last,
    ]
  }
  let dns = layout == Combined || role == Dns
  let dhcp = layout == Combined || role == Dhcp
  let args = [
    "-C",
    "/dev/null",
    "--no-resolv",
    "--no-hosts",
    if dns {
      "--txt-record=ready.openlepus.test," + daemon.dns_marker()
    } else {
      "--port=0"
    },
    "--interface=" + interface,
    "--bind-interfaces",
    "--user=nobody",
    "--group=nobody",
  ]
  if dns {
    match intent.resolver {
      LocalOnly => ()
      FromLease => args.push("--servers-file=" + WAN_SERVERS)
      Static(ip) => {
        guard wan is Some(port) else { fail("missing uplink") }
        args.push("--server=\{ip}@\{port}")
      }
    }
    args.append(records)
  }
  if dhcp {
    args.push("--dhcp-range=\{intent.first},\{intent.last},\{intent.mask},1h")
    args.push("--dhcp-option=3,\{intent.address}")
    args.push("--dhcp-option=6,\{intent.address}")
    args.push("--dhcp-leasefile=" + lease_file)
    // A fallback boot can inherit a confirmed plan, after the previous
    // clients have released their leases. Keep its static addresses out
    // of dynamic allocation without importing another provider's leases.
    for entry in reservations {
      args.push("--dhcp-host=\{entry.mac},\{entry.address}")
    }
  }
  args.push("--pid-file=" + daemon.pidfile())
  args.push("--log-facility=-")
  if intent.subnet == Radio {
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
  role~ : @service.Role = Dns,
) -> Array[String] raise {
  dns_args(
    {
      subnet: Lan,
      address: s.lan,
      mask: s.port(Lan).netmask(),
      first: s.first,
      last: s.last,
      resolver: match s.wan_mode {
        Static => Static(s.resolver)
        Dhcp => FromLease
      },
    },
    self.services.layout,
    role,
    interface=self.lan,
    lease_file=@router.lease_path(),
    records=self.dns_records(),
    reservations=s.reservations,
    wan=self.wan,
    option=self.services.option,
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
  alternate~ : String? = None,
  reload~ : Bool,
) -> Unit {
  let content = match resolver {
    Some(ip) if alternate is Some(other) =>
      "server=\{ip}@\{self.wan}\nserver=\{other}@\{self.wan}\n"
    Some(ip) => "server=\{ip}@\{self.wan}\n"
    None => ""
  }
  let tmp = WAN_SERVERS + ".tmp"
  @fs.write_text(tmp, content, permission=0o644)
  @fs.rename(tmp, WAN_SERVERS)
  if reload {
    self.services.reload_dns()
  }
}

///|
async fn Wired::start_lan_dns(
  self : Wired,
  s : @model.Settings,
  repair~ : Bool = false,
) -> Unit {
  self.services.launch(
    role => self.lan_dns_args(s, role~),
    repair~,
    reservations=s.reservations,
  )
}

///|
fn Listeners::radio_args(
  self : Listeners,
  role : @service.Role,
) -> Array[String] raise {
  dns_args(
    {
      subnet: Radio,
      address: lab_wireless.address,
      mask: lab_wireless.netmask(),
      first: "10.43.0.20",
      last: "10.43.0.80",
      resolver: LocalOnly,
    },
    self.layout,
    role,
    interface="wlan0",
    lease_file="/run/wlan.leases",
    records=lab_dns_records(),
    option=self.option,
  )
}

///|
/// The subnet was not checked while its interface was down. Re-establish
/// this prerequisite during activation, outside the periodic repair count.
async fn Listeners::resume_wireless_dns(self : Listeners) -> Unit {
  let current = self.status(lab_wireless.address)
  if current == Ready {
    return
  }
  guard current == Drifted else { fail("wireless DNS unavailable") }
  self.launch(role => self.radio_args(role), repair=true)
  guard self.status(lab_wireless.address) == Ready else {
    fail("wireless services not ready")
  }
}
