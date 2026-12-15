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
async fn leases() -> Array[@model.Lease] {
  let leases : Array[@model.Lease] = []
  for line in @fs.read_lines(lease_path()) {
    if line.split(" ").to_array() is [expires, mac, address, name, ..] {
      leases.push({
        expires: expires.to_owned(),
        mac: mac.to_owned(),
        address: address.to_owned(),
        name: if name == "*" {
          ""
        } else {
          name.to_owned()
        },
      })
    }
  }
  leases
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
  guard @fs.read_text(live.path(Ports)).split(" ").to_array() is [wan, lan] else {
    return None
  }
  let (deadline, settings) = active_settings()
  let radio = Some(wireless_status()) catch { _ => None }
  let wan = wan.to_owned()
  let port = counters(wan, settings.wan + "/24")
  let sample = @metrics.wan_counters(wan, port)
  let state : @model.NetworkSample = {
    controller,
    wired_request: wired.queued(deadline),
    wireless_request: if radio is Some(status) {
      wireless.queued(status.deadline)
    } else {
      None
    },
    health: live.health(),
    wireless: radio,
    release: if slot() is Some(_) {
      Some(@fs.read_text("/etc/release").trim().to_owned())
    } else {
      None
    },
    slot: slot(),
    trial: trial_boot(),
    wan: port,
    traffic: None,
    lan: counters(lan.to_owned(), settings.lan + "/24"),
    online: @fs.read_text(live.path(Link)) == "up",
    leases: leases(),
    settings,
    deadline,
  }
  Some({ state, sample, })
}
