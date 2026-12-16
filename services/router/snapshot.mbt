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
fn parse_leases(lines : Array[String]) -> Array[@model.Lease] raise {
  let leases : Array[@model.Lease] = []
  let rows : Map[(String, String), Int32] = Map([])
  for line in lines {
    // Old addresses and quarantines prevent reuse without adding clients.
    if line.is_blank() ||
      line.has_prefix("#declined ") ||
      line.has_prefix("#held ") {
      continue
    }
    guard line.split(" ").filter(s => !s.is_empty()).to_array()
      is [expires, raw_mac, address, name, ..] &&
      @model.mac_address(raw_mac) is Some(mac) else {
      fail("incomplete lease record")
    }
    let lease : @model.Lease = {
      expires: expires.to_owned(),
      mac,
      address: address.to_owned(),
      name: if name == "*" {
        ""
      } else {
        name.to_owned()
      },
    }
    let key = (lease.mac, lease.address)
    if rows.get(key) is Some(i) {
      leases[i] = lease
    } else {
      rows[key] = leases.length()
      leases.push(lease)
    }
  }
  leases
}

///|
/// Native records include a boot-relative deadline. Protect the whole
/// last second, even if the wall clock has moved since publication.
fn conflicts(
  settings : @model.Settings,
  lines : Array[String],
  uptime : UInt64,
  epoch : UInt64,
) -> Bool raise {
  let reference = []
  for line in lines {
    let (address, deadline) = match line.split(" ").to_array() {
      ["#declined" | "#held", address, deadline] => (address, deadline)
      ["#declined" | "#held", ..] => fail("incomplete address hold")
      [_, _, address, _, _, _, deadline] => (address, deadline)
      _ => {
        reference.push(line)
        continue
      }
    }
    if address == settings.lan &&
      @string.parse_uint64(deadline, radix=10) >= uptime {
      return true
    }
  }
  settings.lease_conflict(parse_leases(reference), Some(epoch))
}

///|
/// Read the authoritative table both on admission and after the owner
/// has stopped DHCP. A lease can be granted while the request is queued.
pub async fn lease_conflict(settings : @model.Settings) -> Bool {
  conflicts(
    settings,
    @fs.read_lines(lease_path()),
    @metrics.uptime_seconds(),
    @env.now() / 1000UL,
  )
}

///|
/// A failed read is local to the lease display. Admission still uses the
/// strict reader so an unreadable table cannot bypass a conflict check.
async fn State::lease_table(self : State) -> (Array[@model.Lease], UInt64?) {
  try {
    let entries = parse_leases(@fs.read_lines(self.path(Leases)))
    (entries, Some(@env.now() / 1000UL))
  } catch {
    err if @async.is_being_cancelled() => raise err
    _ => ([], None)
  }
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
  let { deadline, settings, trial_id, uplink, } = live.active()
  let record = Some(live.radio()) catch {
    err if @async.is_being_cancelled() => raise err
    _ => None
  }
  let (leases, wired_dhcp_epoch) = live.lease_table()
  let health = live.health()
  let sampled_at = @metrics.uptime_seconds()
  let active = uplink
    .unwrap_or_else(() => settings.initial_uplink())
    .at(sampled_at)
  let gateway_ping = match active.gateway {
    Some(target) => live.gateway(target)
    None => None
  }
  let observations : @model.NetworkEvidence = {
    sampled_at,
    gateway_ping,
    internet: Unverified,
    radio: record.map(r => r.observation),
    wired_dhcp_epoch,
  }
  let status = record.bind(r => r.status)
  let wireless_request = if status is Some(current) {
    wireless.queued(current.deadline)
  } else {
    None
  }
  let (evidence, radio) = radio_snapshot(
    observations, status, controller, wireless_request,
  )
  let port = counters(wan, active.address.map(ip => ip.cidr()).unwrap_or(""))
  let sample = @metrics.wan_counters(wan, port)
  let state : @model.NetworkSample = {
    controller,
    storage: Some(live.storage()),
    wired_request: wired.queued(deadline),
    wireless_request,
    health,
    wireless_subnet,
    wireless: radio,
    release: if slot() is Some(_) {
      Some(@fs.read_text("/etc/release").trim().to_owned())
    } else {
      None
    },
    slot: slot(),
    trial: trial_boot(),
    wan: port,
    uplink: Some(active),
    traffic: None,
    lan: counters(lan, settings.port(Lan).cidr()),
    online: controller == Some(Current) &&
    active.gateway is Some(target) &&
    evidence.gateway(target, evidence.sampled_at).0 == Reply,
    evidence: Some(evidence),
    leases,
    settings,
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
