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
#derive(Eq, Debug)
pub(all) enum Command {
  Subscribe(Array[Topic])
  Unsubscribe(Array[Topic])
  Refresh
}

///|
/// A snapshot covers the requested topics. An update carries only changes.
#derive(Eq, Debug)
pub(all) enum Frame {
  Snapshot(UInt64, Values)
  Update(UInt64, Values)
  Unavailable
  Heartbeat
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
  /// Only the kind of outstanding work is public. Never include the request.
  wired_request : TrialAction?
  wireless_request : TrialAction?
  health : Array[ServiceStatus]?
  wireless : WirelessStatus?
  release : String?
  slot : BootSlot?
  trial : Bool
  wan : PortStatus
  lan : PortStatus
  traffic : WanRate?
  online : Bool
  leases : Array[Lease]
  settings : Settings
  deadline : Int32
}
