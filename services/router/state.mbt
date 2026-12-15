///|
/// Each producer owns its last public value. The files outlive the manager,
/// so a new subscriber can always reconstruct state after a restart.
pub(all) enum Event {
  Wired(@model.Settings, deadline~ : Int32)
  Wireless(@model.WirelessStatus)
  Link(Bool)
  Ports(wan~ : String, lan~ : String)
  Health(@model.NetworkKind, Array[@model.ServiceStatus])
  SystemConfirmed
}

///|
#derive(Eq, Hash)
priv enum Record {
  Progress
  Active
  Wireless
  Link
  Ports
  WiredHealth
  WirelessHealth
  Leases
  Confirmed
}

///|
fn Record::name(self : Record) -> String {
  match self {
    Progress => "network-progress"
    Active => "active"
    Wireless => "wifi/status"
    Link => "link"
    Ports => "ports"
    WiredHealth => "wired-health"
    WirelessHealth => "wifi/health"
    Leases => "leases"
    Confirmed => "confirmed"
  }
}

///|
priv struct State {
  root : String
  previous : Map[Record, String]
  mut writing : Bool
}

///|
fn State::State(root : String) -> State {
  { root, previous: {}, writing: false, }
}

///|
let live : State = State("/run")

///|
fn State::path(self : State, record : Record) -> String {
  self.root + "/" + record.name()
}

///|
/// Rename after the complete write. Private requests are never watched.
async fn replace(
  path : String,
  body : String,
  permission~ : Int32 = 0o644,
) -> Unit {
  let tmp = path + ".tmp"
  @fs.write_text(tmp, body, permission~)
  @fs.rename(tmp, path)
}

///|
async fn State::publish(self : State, event : Event) -> Unit {
  let (record, body) : (Record, String) = match event {
    Wired(settings, deadline~) =>
      (Active, deadline.to_string() + "\n" + settings.encode())
    Wireless(status) => (Wireless, status.encode())
    Link(up) => (Link, if up { "up" } else { "down" })
    Ports(wan~, lan~) => (Ports, "\{wan} \{lan}")
    Health(kind, values) => {
      let record : Record = match kind {
        Wired => WiredHealth
        Wireless => WirelessHealth
      }
      (record, @json.ToJson::to_json(values).stringify())
    }
    SystemConfirmed => (Confirmed, "yes")
  }
  let path = self.path(record)
  if self.previous.get(record) == Some(body) && @fs.exists(path) {
    return
  }
  replace(path, body)
  self.previous[record] = body
}

///|
pub async fn publish(event : Event) -> Unit {
  live.publish(event)
}

///|
pub async fn clear_wireless() -> Unit {
  for record in [Record::Wireless, WirelessHealth] {
    let path = live.path(record)
    if @fs.exists(path) {
      @fs.remove(path)
    }
    live.previous.remove(record)
  }
}

///|
/// Watch public status and dnsmasq's lease file only. Inotify changes are
/// hints to reload the current snapshot, never a log of private file contents.
/// Sample progress on the existing tick. A checkpoint must not trigger extra
/// WAN samples or wake a subscriber when nothing public changed.
async fn State::watcher(self : State) -> @fs.Watcher {
  let records : Array[Record] = [
    Active,
    Wireless,
    Link,
    Ports,
    WiredHealth,
    WirelessHealth,
    Leases,
    Confirmed,
  ]
  @fs.Watcher(self.root, ignored_paths=path => {
    path != "wifi" && !records.any(record => record.name() == path)
  })
}

///|
pub async fn watch(changed : () -> Unit) -> Unit {
  let watcher = live.watcher()
  defer watcher.close()
  for ;; {
    watcher.wait_any()
    changed()
  }
}
