///|
/// Each producer owns its last public value. The files outlive the manager,
/// so a new subscriber can always reconstruct state after a restart.
#derive(Eq)
pub(all) enum Event {
  Wired(
    @model.Settings,
    uplink~ : @model.Uplink,
    deadline~ : Int32,
    trial_id~ : String?,
    setup_lan~ : String?,
  )
  Wireless(@model.WirelessStatus?, @model.RadioObservation)
  Gateway(@model.GatewayPing)
  Ports(wan~ : String, lan~ : String, wireless_subnet~ : @model.IPv4Interface?)
  Health(@model.NetworkKind, Array[@model.ServiceStatus])
  Storage(@model.NetworkKind, @model.StorageState)
  SystemConfirmed
}

///|
/// Port roles and per-board reservations are established before the first
/// checkpoint, including on a wired device without a wireless interface.
#derive(ToJson, FromJson)
priv struct Ports {
  wan : String
  lan : String
  wireless_subnet : @model.IPv4Interface?
}

///|
async fn State::ports(self : State) -> Ports {
  @json.from_json(
    @json.parse(@fs.read_text(self.path(Ports)), reject_duplicate_keys=true),
  )
}

///|
/// Apply and rollback change intent and evidence together. A reader must
/// never pair the station list from one AP with another AP's readiness.
#derive(ToJson, FromJson)
priv struct RadioRecord {
  status : @model.WirelessStatus?
  observation : @model.RadioObservation
}

///|
#derive(Eq, Hash)
priv enum Record {
  Progress
  Active
  Wireless
  Link
  ObservationChanged
  Ports
  WiredHealth
  WirelessHealth
  WiredStorage
  WirelessStorage
  Leases
  LeaseStorage
  Confirmed
}

///|
fn Record::name(self : Record) -> String {
  match self {
    Progress => "observations/network-progress"
    Active => "active"
    Wireless => "wifi/status"
    Link => "observations/link"
    ObservationChanged => "observation-changed"
    Ports => "ports"
    WiredHealth => "observations/wired-health"
    WirelessHealth => "wifi/health"
    WiredStorage => "wired-storage"
    WirelessStorage => "wireless-storage"
    Leases => "leases"
    LeaseStorage => "dhcp.storage"
    Confirmed => "confirmed"
  }
}

///|
priv struct State {
  root : String
  mut profile : String?
  mut leases : LeaseSource
  previous : Map[Record, String]
  observations : Map[Record, Event]
  mut writing : Bool
}

///|
fn State::State(
  root : String,
  profile~ : String? = @env.get_env_var("OPENLEPUS_SERVICES"),
) -> State {
  {
    root,
    profile,
    leases: LeaseSource(profile),
    previous: {},
    observations: {},
    writing: false,
  }
}

///|
let live : State = State("/run")

///|
fn State::native_dns(self : State) -> Bool {
  self.profile is Some("native" | "dns")
}

///|
priv enum DirectImage {
  Wired
  Board
  RadioLab
}

///|
/// The device carries both workers. Only isolated comparison images
/// include a reference daemon and can select a different service layout.
fn direct_services(
  requested : String?,
  dhcp~ : Bool,
  dns~ : Bool,
  reference~ : Bool,
  image~ : DirectImage = Wired,
) -> String? raise {
  if reference && !(image is Board) {
    // A comparison executable is never an implicit replacement for
    // a missing native worker. Check the entire selected pair.
    return match (requested, dhcp, dns) {
      (Some("combined" | "split"), false, false)
      | (Some("dhcp"), true, false)
      | (Some("dns"), false, true) => requested
      _ => fail("ambiguous LAN service ownership")
    }
  }
  let expected = match image {
    RadioLab => Some("native")
    Wired | Board => None
  }
  guard !reference && dhcp && dns && requested == expected else {
    fail("unexpected native LAN service selection")
  }
  Some("native")
}

///|
/// Resolve a direct router before discovering ports or watching leases.
/// Installed media keep their own launch contract.
pub async fn prepare_lan_services() -> String? {
  let requested = @env.get_env_var("OPENLEPUS_SERVICES")
  guard is_router() else { return requested }
  let image : DirectImage = if @fs.exists("/network") {
    if @ports.r3_uplink(@env.get_env_var("OPENLEPUS_WAN")) ||
      @ports.r3_lan(@env.get_env_var("OPENLEPUS_LAN")) {
      Board
    } else {
      Wired
    }
  } else if @env.get_env_var("OPENLEPUS_SLOT") is None && @fs.exists("/lab") {
    RadioLab
  } else {
    return requested
  }
  let profile = direct_services(
    requested,
    dhcp=@fs.exists("/usr/sbin/lepus-dhcpd"),
    dns=@fs.exists("/usr/sbin/lepus-dnsd"),
    reference=@fs.exists("/usr/sbin/dnsmasq"),
    image~,
  )
  if profile != live.profile {
    live.profile = profile
    live.leases = LeaseSource(profile)
  }
  profile
}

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
/// Stage and replace periodic reports in a directory ignored by both
/// watchers. Even ignored files in /run cause a scan on create or rename.
/// Retry once when the report directory is missing, including after removal.
async fn replace_report(path : String, body : String) -> Unit {
  replace(path, body, permission=0o600) catch {
    @os_error.OsError(NotFound, ..) as err => {
      guard path.rev_split_once("/") is Some((dir, _)) else { raise err }
      @fs.mkdir(dir.to_owned(), permission=0o700, allow_existing=true)
      replace(path, body, permission=0o600)
    }
    err => raise err
  }
}

///|
async fn State::publish(self : State, event : Event) -> Unit {
  let (record, body) : (Record, String) = match event {
    Wired(settings, uplink~, deadline~, trial_id~, setup_lan~) => {
      let active : Active = {
        settings,
        uplink: Some(uplink),
        deadline,
        trial_id,
        setup_lan,
      }
      (Active, @json.ToJson::to_json(active).stringify())
    }
    Wireless(status, observation) => {
      let radio : RadioRecord = { status, observation, }
      (Wireless, @json.ToJson::to_json(radio).stringify())
    }
    Gateway(ping) => (Link, @json.ToJson::to_json(ping).stringify())
    Storage(kind, status) => {
      let record : Record = match kind {
        Wired => WiredStorage
        Wireless => WirelessStorage
      }
      (record, @json.ToJson::to_json(status).stringify())
    }
    Ports(wan~, lan~, wireless_subnet~) => {
      let ports : Ports = { wan, lan, wireless_subnet, }
      (Ports, @json.to_json(ports).stringify())
    }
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
  match record {
    WiredHealth | Link => replace_report(path, body)
    _ => replace(path, body)
  }
  self.previous[record] = body
  // Timed records renew even when the result stays identical. The normal
  // tick reads the new times. Wake the shared WAN sampler between ticks
  // only for a changed result, trial or station list.
  let value = match event {
    Gateway(ping) => Event::Gateway({ ..ping, at: 0UL, })
    Wireless(status, observation) =>
      Wireless(status, { ..observation, at: 0UL, })
    Health(kind, values) =>
      Health(kind, values.map(status => { ..status, at: None, }))
    _ => return
  }
  if self.observations.get(record) != Some(value) {
    // Only an inotify hint. Readers never depend on the marker's contents.
    @fs.write_text(self.path(ObservationChanged), record.name()) catch {
      err if @async.is_being_cancelled() => raise err
      _ => return
    }
    self.observations[record] = value
  }
}

///|
pub async fn publish(event : Event) -> Unit {
  live.publish(event)
}

///|
/// The new owner invalidates earlier work before its first checkpoint.
/// Retain the old active record during takeover for read-only diagnosis.
pub async fn begin_owner() -> Bool {
  let restarting = wired.claim()
  if restarting {
    clear_wireless()
    for record in [Record::WiredHealth, Link] {
      @fs.remove(live.path(record), allow_missing=true)
    }
  }
  restarting
}

///|
pub async fn clear_wireless() -> Unit {
  wireless.discard()
  for record in [Record::Wireless, WirelessHealth] {
    let path = live.path(record)
    if @fs.exists(path) {
      @fs.remove(path)
    }
    live.previous.remove(record)
    live.observations.remove(record)
  }
}

///|
/// Watch public status, the lease file and its worker boundary. Changes are
/// hints to reload the current snapshot, never a log of private file contents.
/// Sample progress on the existing tick. A checkpoint must not trigger extra
/// WAN samples or wake a subscriber when nothing public changed.
async fn State::watcher(self : State) -> @fs.Watcher {
  let records : Array[Record] = [
    Active,
    ObservationChanged,
    Ports,
    WiredStorage,
    WirelessStorage,
    Confirmed,
  ]
  @fs.Watcher(self.root, ignored_paths=path => {
    path != "wifi" &&
    !self.leases.relevant(path) &&
    !records.any(record => record.name() == path)
  })
}

///|
async fn State::watch(
  self : State,
  changed : () -> Unit,
  ready~ : () -> Unit = () => (),
) -> Unit {
  let watcher = self.watcher()
  self.leases.listening(true)
  defer {
    self.leases.listening(false)
    watcher.close()
  }
  // Register before requesting a snapshot so that changes in the gap
  // between a failed watcher and its replacement cannot be missed.
  ready()
  for ;; {
    let batch = watcher.wait()
    if batch.any(event => self.leases.affects(event)) {
      self.leases.invalidate()
    }
    changed()
  }
}

///|
pub async fn watch(
  changed : () -> Unit,
  ready~ : () -> Unit = () => (),
) -> Unit {
  live.watch(changed, ready~)
}
