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
  if self is (RadioDns | Dnsd(Radio)) {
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
  if daemon is Dnsd(_) {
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
  if daemon is Dhcpd(_) {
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
/// Keep the desired pair for targeted repairs. Only the reference adapter
/// needs a servers file.
async fn Wired::set_resolver(
  self : Wired,
  resolver : String?,
  alternate~ : String? = None,
  reload~ : Bool,
) -> Unit {
  if self.services.worker(Dns) is Dnsd(_) {
    self.services.desired = { primary: resolver, alternate, }
    if reload {
      self.services.reload_dns()
    }
    return
  }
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
/// The network owner calls this only from its serialized reconciliation
/// loop, after authenticating and binding the request to its generation.
/// Never substitute a trial candidate for the confirmed listener settings.
fn lan_replacement_settings(
  owner : Persistence[@model.Settings],
  instance : @service.Instance,
) -> @model.Settings raise {
  guard instance.subnet == Lan &&
    owner.can_apply() &&
    owner.trial is Confirmed(settings) else {
    fail("listener replacement unavailable")
  }
  settings
}

///|
/// Replace only the selected LAN role using the same arguments and
/// reservations as normal activation. The caller owns request admission,
/// trial serialization, operation results and shutdown handling.
async fn Wired::replace_lan_listener(
  self : Wired,
  owner : Persistence[@model.Settings],
  instance : @service.Instance,
  retry~ : Bool = false,
) -> Unit {
  let settings = lan_replacement_settings(owner, instance)
  guard !@async.is_being_cancelled() else {
    fail("listener replacement cancelled")
  }
  self.services.launch(
    role => self.lan_dns_args(settings, role~),
    replace=if retry { None } else { Some(instance) },
    retry=if retry { Some(instance) } else { None },
    reservations=settings.reservations,
  )
}

///|
/// Called by the authenticated request adapter on the network owner's
/// serialized loop. The gate only correlates requests; it is not authority.
async fn Wired::request_lan_restart(
  self : Wired,
  owner : Persistence[@model.Settings],
  gate : @service.RestartGate,
  request : @service.RestartRequest,
) -> @service.RestartAdmission {
  let role : @service.Role = match request.target {
    LanDhcp => Dhcp
    LanDns => Dns
    _ => return Unavailable
  }
  let runtime = match role {
    Dhcp => self.services.dhcp
    Dns => self.services.dns
  }
  let candidate = if self.services.replacement is Some(pending) &&
    pending.instance.role == role &&
    pending.retired {
    Some((pending.instance, true))
  } else if runtime.snapshot().running {
    Some((@service.capture(runtime), false))
  } else {
    None
  }
  let epoch = match candidate {
    Some((instance, _)) => instance.epoch
    None => request.epoch
  }
  let decision = gate.admit(
    request,
    epoch~,
    available=candidate is Some(_) &&
      owner.can_apply() &&
      !self.services.writing,
  )
  guard decision == Accepted else { return decision }
  guard candidate is Some((instance, retry)) else {
    ignore(gate.finish(request, RestartFailed))
    return Finished(RestartFailed)
  }
  let result : @service.RestartResult = try {
    self.replace_lan_listener(owner, instance, retry~)
    RestartSucceeded
  } catch {
    err if @async.is_being_cancelled() => {
      ignore(gate.finish(request, RestartFailed))
      raise err
    }
    _ => RestartFailed
  }
  guard gate.finish(request, result) else { fail("restart result lost") }
  Finished(result)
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
