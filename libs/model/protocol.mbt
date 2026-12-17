///|
/// Same-origin WebSocket endpoint for live system readings.
pub const WS_PATH : String = "/api/v1/ws"

///|
#derive(Eq, Hash, Debug)
pub(all) enum Topic {
  Hostname
  Uptime
  Memory
  Network
  Maintenance
}

///|
/// Device-side work, shared by every operator. Writing measures the fraction
/// of the inactive image stored by the device, independent of browser uploads.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum Maintenance {
  Idle
  Receiving
  Writing(percent~ : Int32)
  Verifying
  Confirming
  Restarting
  Resetting
}

///|
/// Memory counters are always sent together from the same sample.
#derive(Eq, Debug)
pub(all) struct MemorySample {
  total_bytes : UInt64
  available_bytes : UInt64
}

///|
/// None means this message does not carry the topic.
#derive(Eq, Debug)
pub(all) struct Values {
  hostname : String?
  uptime_seconds : UInt64?
  memory : MemorySample?
  network : NetworkSample?
  maintenance : Maintenance?
}

///|
/// Recovery must carry all selected topics together so that an old clock
/// or maintenance state cannot enable a change on a partial update.
pub fn Values::restores_control(self : Values, previous : Values) -> Bool {
  previous.network is Some(before) &&
  before.controller != Some(Current) &&
  self.network is Some({ controller: Some(Current), .. })
}

///|
#derive(Eq, Debug)
pub(all) enum Command {
  Subscribe(Array[Topic])
  Unsubscribe(Array[Topic])
  Refresh
  WatchHistory(UInt64)
  UnwatchHistory
}

///|
/// Each producer owns its own window. One can remain readable during
/// failure or replacement of the other.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct Journal {
  network : JournalWindow?
  manager : JournalWindow?
}

///|
/// A snapshot covers the requested topics. An update carries only changes.
/// History and independent progress echo the view ID. Neither consumes a
/// state revision or gives a reader permission to enable network commands.
#derive(Eq, Debug)
pub(all) enum Frame {
  Snapshot(UInt64, Values)
  Update(UInt64, Values)
  Unavailable
  Heartbeat
  History(UInt64, Journal?)
  Progress(UInt64, Maintenance)
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct PortStatus {
  address : String
  rx : String
  tx : String
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct Lease {
  name : String
  mac : String
  address : String
  expires : String
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct NetworkSample {
  /// Older or unverifiable observations are read-only.
  controller : ControllerState?
  /// Absent only on readers of the earlier network snapshot format.
  storage : StorageStatus?
  /// Only the kind of outstanding work is public. Never include the request.
  wired_request : TrialAction?
  wireless_request : TrialAction?
  health : Array[ServiceStatus]?
  /// Board reservation, independent of the current AP observation.
  wireless_subnet : IPv4Interface?
  wireless : WirelessStatus?
  /// A random public tag for this installed boot. Never the kernel boot ID.
  boot_session : String?
  release : String?
  slot : BootSlot?
  trial : Bool
  wan : PortStatus
  /// Live WAN information. Absent in older static-only snapshots.
  uplink : Uplink?
  lan : PortStatus
  traffic : WanRate?
  /// Kept for v1 readers. New readers require target and timing evidence.
  online : Bool
  evidence : NetworkEvidence?
  leases : Array[Lease]
  /// The Linux MoonBit worker publishes pool capacity separately from clients.
  dhcp : DhcpStatus?
  /// Absent on older snapshots and providers without DNS measurements.
  dns : DnsStatus?
  settings : Settings
  /// Factory address to return to until the first wired plan is confirmed.
  setup_lan : String?
  deadline : Int32
  trial_id : String?
}
