///|
async fn counters(dev : String, address : String) -> @model.PortStatus {
  let root = "/sys/class/net/" + dev + "/statistics/"
  {
    address,
    rx: @fs.read_text(root + "rx_bytes").trim().to_owned(),
    tx: @fs.read_text(root + "tx_bytes").trim().to_owned(),
  }
}

///|
pub fn lease_path() -> String {
  live.path(Leases)
}

///|
/// Read the authoritative table both on admission and after the owner
/// has stopped DHCP. A lease can be granted while the request is queued.
pub async fn lease_conflict(settings : @model.Settings) -> Bool {
  let lines = @fs.read_lines(lease_path())
  if native_dhcp() {
    guard lines is [header, ..] && header.has_prefix("#pool ") else {
      fail("unavailable DHCP table")
    }
  }
  let existing = if settings.reservations.is_empty() {
    []
  } else {
    live.active().settings.reservations
  }
  conflicts(
    settings,
    lines,
    @metrics.uptime_seconds(),
    @env.now() / 1000UL,
    existing~,
  )
}

///|
async fn State::gateway(self : State, target : String) -> @model.GatewayPing? {
  let ping : @model.GatewayPing = @json.from_json(
    @json.parse(@fs.read_text(self.path(Link)), reject_duplicate_keys=true),
  ) catch {
    err if @async.is_being_cancelled() => raise err
    _ => return None
  }
  if ping.target == target {
    Some(ping)
  } else {
    None
  }
}

///|
async fn State::health(self : State) -> Array[@model.ServiceStatus]? {
  let statuses : Array[@model.ServiceStatus] = []
  for record in [Record::WiredHealth, WirelessHealth] {
    let values : Array[@model.ServiceStatus] = @json.from_json(
      @json.parse(@fs.read_text(self.path(record))),
    ) catch {
      _ => continue
    }
    statuses.append(values)
  }
  if statuses.is_empty() {
    None
  } else {
    Some(statuses)
  }
}

///|
pub async fn snapshot() -> @metrics.NetworkReading? {
  guard is_router() else { return None }
  // Read authority first. A recovery during this read must not endorse
  // records we fetched before the owner's new checkpoint.
  let controller = live.controller()
  let { wan, lan, wireless_subnet, } = live.ports()
  let { deadline, settings, trial_id, uplink, setup_lan, } = live.active()
  let record = Some(live.radio()) catch {
    err if @async.is_being_cancelled() => raise err
    _ => None
  }
  let health = live.health()
  let status = record.bind(r => r.status)
  // Sample time after reading both writers. A tick while reading must
  // not make a newly published report appear to come from the future.
  let (read_lan, read_radio) = dns_scopes(
    live.native_dns(),
    controller,
    deadline,
    status,
  )
  let wired_dns = if read_lan { live.read_dns(Lan) } else { None }
  let wireless_dns = if read_radio { live.read_dns(Radio) } else { None }
  let sampled_at = @metrics.uptime_seconds()
  // Pair the two clocks before any further asynchronous reads. A wall
  // clock sampled later can move expiry by a second during a slow read.
  let wall = @env.now() / 1000UL
  let active = uplink
    .unwrap_or_else(() => settings.initial_uplink())
    .at(sampled_at)
  let gateway_ping = match active.gateway {
    Some(target) => live.gateway(target)
    None => None
  }
  let port = counters(wan, active.address.map(ip => ip.cidr()).unwrap_or(""))
  let sample = @metrics.wan_counters(wan, port)
  let lan_port = counters(lan, settings.port(Lan).cidr())
  let storage = Some(live.storage())
  let trial = trial_boot()
  let wired_request = wired.queued(deadline)
  let tf = direct_tf()
  let release = if slot() is Some(_) { installed_release() } else { None }
  let wireless_request = if status is Some(current) {
    wireless.queued(current.deadline)
  } else {
    None
  }
  let dns : @model.DnsStatus? = if live.native_dns() {
    Some({
      wired: wired_dns.bind(r => {
        r.0.observation(r.1, r.2, sampled_at, local_only=false)
      }),
      wireless: wireless_dns.bind(r => {
        r.0.observation(r.1, r.2, sampled_at, local_only=true)
      }),
    })
  } else {
    None
  }
  // Finish all other I/O before accepting the lease source generation.
  let (leases, wired_dhcp_epoch, dhcp) = live.lease_snapshot(sampled_at, wall~)
  let observations : @model.NetworkEvidence = {
    sampled_at,
    gateway_ping,
    internet: Unverified,
    radio: record.map(r => r.observation),
    wired_dhcp_epoch,
  }
  let (evidence, radio) = radio_snapshot(
    observations, status, controller, wireless_request,
  )
  let state : @model.NetworkSample = {
    controller,
    storage,
    wired_request,
    wireless_request,
    health,
    wireless_subnet,
    tf_build: if tf {
      installed_release()
    } else {
      None
    },
    tf_operations: if tf {
      Some(true)
    } else {
      None
    },
    boot_session: boot_session(),
    wireless: radio,
    release,
    slot: slot(),
    trial,
    wan: port,
    uplink: Some(active),
    traffic: None,
    lan: lan_port,
    online: controller == Some(Current) &&
    active.gateway is Some(target) &&
    evidence.gateway(target, evidence.sampled_at).0 == Reply,
    evidence: Some(evidence),
    leases,
    dhcp,
    dns,
    settings,
    setup_lan,
    deadline,
    trial_id,
  }
  Some({ state, sample, })
}

///|
/// Keep a trial visible while suppressing associations that the owner
/// can no longer verify. Older readers see no stale station identities.
fn radio_snapshot(
  evidence : @model.NetworkEvidence,
  status : @model.WirelessStatus?,
  controller : @model.ControllerState?,
  request : @model.TrialAction?,
) -> (@model.NetworkEvidence, @model.WirelessStatus?) {
  if status is Some(_) &&
    evidence.radio is Some({ source: AccessPoint, stations_known: true, .. }) &&
    evidence.radio_state(controller, request, evidence.sampled_at).0 == Ready {
    return (evidence, status)
  }
  let radio = evidence.radio.map(r => { ..r, stations_known: false, })
  ({ ..evidence, radio, }, status.map(s => { ..s, stations: [], }))
}

///|
/// Choose both readers from the same controller observation before either
/// read can yield. Each trial suppresses only its own DNS evidence.
fn dns_scopes(
  native : Bool,
  controller : @model.ControllerState?,
  deadline : Int32,
  status : @model.WirelessStatus?,
) -> (Bool, Bool) {
  guard native && controller is Some(Current) else { return (false, false) }
  (deadline == 0, status is Some({ enabled: true, deadline: 0, .. }))
}
