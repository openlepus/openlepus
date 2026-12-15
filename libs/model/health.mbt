///|
/// Progress of the network owner, independent of the transport and its
/// individual services. A missing observation cannot authorize changes.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum ControllerState {
  Current
  Stale
}

///|
/// Evidence about one resource. Missing evidence never authorizes a repair.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum Condition {
  Ready
  Disabled
  Drifted
  TimedOut
  Unknown
}

///|
/// A service may own several features. One dnsmasq instance supplies both
/// DHCP and DNS to its subnet.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum NetworkService {
  LanDhcpDns
  WirelessDhcpDns
  ManagementProxy
  Forwarding
  AccessPoint
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct ServiceStatus {
  service : NetworkService
  condition : Condition
  /// Seconds since boot at the last completed check, including failed checks.
  at : UInt64?
  /// Successful corrective actions since this controller started.
  repairs : UInt64
}
