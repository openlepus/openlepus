///|
/// A fixed list keeps the diagnostics independent of client and query counts.
#derive(Eq, Debug)
pub(all) enum Diagnostic {
  Uplink
  LocalDns
  UpstreamDns
  Health(@model.NetworkService)
  Store(@model.NetworkKind)
}

///|
pub fn diagnostics() -> Array[Diagnostic] {
  [
    Uplink,
    LocalDns,
    UpstreamDns,
    Health(LanDhcpDns),
    Health(Forwarding),
    Health(ManagementProxy),
    Health(WirelessDhcpDns),
    Health(AccessPoint),
    Store(Wired),
    Store(Wireless),
  ]
}

///|
pub fn Diagnostic::label(self : Diagnostic) -> Message {
  match self {
    Uplink => GatewayPing
    LocalDns => LocalDns
    UpstreamDns => UpstreamDns
    Health(service) => Service(service)
    Store(kind) => SettingsStore(kind)
  }
}

///|
pub fn service_lifetime(service : @model.NetworkService) -> UInt64 {
  if service == Forwarding {
    24UL
  } else {
    @model.EVIDENCE_LIFETIME_SECONDS
  }
}
