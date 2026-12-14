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
  wireless : WirelessStatus?
  release : String?
  slot : String?
  trial : Bool
  wan : PortStatus
  lan : PortStatus
  online : Bool
  leases : Array[Lease]
  settings : Settings
  deadline : Int32
}
