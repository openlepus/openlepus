///|
const MEMORY_HISTORY_MINUTES = 15

///|
/// Available history windows in seconds, default first. The Native view
/// and Wasm-GC interactions must agree on the button IDs and selection.
pub fn trend_windows_seconds() -> Array[Int32] {
  [60, 300, MEMORY_HISTORY_MINUTES * 60]
}

///|
/// SVG user units, shared by the static viewBox and the live path builder.
pub const PLOT_WIDTH : Int32 = 1000

///|
pub const PLOT_HEIGHT : Int32 = 200

///|
/// Each axis shows both endpoints and three intermediate labels.
pub const PLOT_INTERVALS : Int32 = 4

///|
pub const PLOT_TICKS : Int32 = PLOT_INTERVALS + 1

///|
pub const TRAFFIC_SECONDS : Int32 = 60

///|
/// Keep settings within reach when the lease table grows.
pub const LEASE_PREVIEW : Int32 = 3

///|
#derive(Eq, Debug)
pub(all) enum Direction {
  Download
  Upload
}

///|
pub fn Direction::name(self : Direction) -> String {
  match self {
    Download => "download"
    Upload => "upload"
  }
}

///|
pub fn Direction::rate(self : Direction, rate : @model.WanRate) -> Double {
  match self {
    Download => rate.download_bps
    Upload => rate.upload_bps
  }
}

///|
#derive(Eq, Hash, Debug)
pub(all) enum Editor {
  Wired
  Wireless
  System
}

///|
fn Editor::name(self : Editor) -> String {
  match self {
    Wired => "wired"
    Wireless => "wifi"
    System => "update"
  }
}

///|
#derive(Eq, Debug)
pub(all) enum Port {
  Wan
  Lan
}

///|
fn Port::name(self : Port) -> String {
  match self {
    Wan => "wan"
    Lan => "lan"
  }
}

///|
#derive(Eq, Debug)
pub(all) enum AddressField {
  Wan
  WanPrefix
  Gateway
  Resolver
  Lan
  LanPrefix
  First
  Last
}

///|
pub fn address_fields() -> Array[AddressField] {
  [Wan, WanPrefix, Gateway, Resolver, Lan, LanPrefix, First, Last]
}

///|
fn AddressField::name(self : AddressField) -> String {
  match self {
    Wan => "wan"
    WanPrefix => "wan-prefix"
    Gateway => "gateway"
    Resolver => "resolver"
    Lan => "lan"
    LanPrefix => "lan-prefix"
    First => "first"
    Last => "last"
  }
}

///|
pub fn AddressField::label(self : AddressField) -> Message {
  match self {
    Wan => WanIp
    WanPrefix => WanPrefix
    Gateway => Gateway
    Resolver => Resolver
    Lan => LanIp
    LanPrefix => LanPrefix
    First => PoolStart
    Last => PoolEnd
  }
}

///|
pub fn AddressField::value(self : AddressField, s : @model.Settings) -> String {
  match self {
    Wan => s.wan
    WanPrefix => s.wan_prefix.to_string()
    Gateway => s.gateway
    Resolver => s.resolver
    Lan => s.lan
    LanPrefix => s.lan_prefix.to_string()
    First => s.first
    Last => s.last
  }
}

///|
pub fn Locale::service_notices(
  self : Locale,
  health : Array[@model.ServiceStatus]?,
  sampled_at~ : UInt64,
  uptime~ : UInt64,
) -> String {
  guard health is Some(services) else { return "" }
  let warnings = []
  for status in services {
    let name = self.text(Service(status.service))
    guard status.at is Some(at) && at <= sampled_at else {
      warnings.push(self.text(ServiceUnknown(name~)))
      continue
    }
    let age = sampled_at.max(uptime) - at
    if age >= (if status.service == Forwarding { 24UL } else { 6UL }) {
      warnings.push(self.text(ServiceStale(name~)))
      continue
    }
    match status.condition {
      Ready | Disabled => ()
      Drifted => warnings.push(self.text(ServiceDrifted(name~)))
      TimedOut =>
        match status.service {
          LanDhcpDns => warnings.push(self.text(DnsTimeout(Wired)))
          WirelessDhcpDns => warnings.push(self.text(DnsTimeout(Wireless)))
          _ => warnings.push(self.text(ServiceUnknown(name~)))
        }
      Unknown => warnings.push(self.text(ServiceUnknown(name~)))
    }
  }
  warnings.join("\n")
}
