///|
/// Time to confirm a wired or wireless change after activation, in seconds.
pub const NETWORK_TRIAL_SECONDS : Int32 = 30

///|
/// The caller chooses how to present validation failures.
#derive(Eq, Debug)
pub(all) enum SettingsProblem {
  WanRange
  WanPrefix
  WanGateway
  LanRange
  LanPrefix
  NetworkOverlap
  ResolverInvalid
  PoolSubnet
  PoolOrder
  PoolConflict
  ReservationInvalid
  ReservationDuplicate
  ReservationLimit
  ReservationUnavailable
  ReservationConflict
  SsidInvalid
  PasswordInvalid
}

///|
/// Only desired settings are durable. Preserve the static values for
/// switching back from DHCP, independently of the current WAN lease.
#derive(Eq, Debug)
pub(all) struct Settings {
  wan_mode : WanMode
  wan : String
  wan_prefix : Int32
  gateway : String
  resolver : String
  lan : String
  lan_prefix : Int32
  first : String
  last : String
  reservations : Array[AddressReservation]
  allow_http : Bool
}

///|
pub fn Settings::initial() -> Settings {
  {
    wan_mode: Static,
    wan: "192.0.2.2",
    wan_prefix: 24,
    gateway: "192.0.2.1",
    resolver: "192.0.2.1",
    lan: "10.42.0.1",
    lan_prefix: 24,
    first: "10.42.0.100",
    last: "10.42.0.150",
    reservations: [],
    allow_http: true,
  }
}

///|
/// Pair every address with its own prefix before deriving routes and masks.
pub fn Settings::port(self : Settings, role : InterfaceRole) -> IPv4Interface {
  match role {
    Wan => { address: self.wan, prefix: self.wan_prefix, }
    Lan => { address: self.lan, prefix: self.lan_prefix, }
  }
}

///|
/// The board's optional wireless subnet stays reserved even while the AP is
/// disabled. The wired plan must still work when wireless comes back.
pub fn Settings::problem(
  self : Settings,
  wireless~ : IPv4Interface? = None,
  rollback_lan~ : String? = None,
) -> SettingsProblem? {
  guard self.wan_prefix is (1..<=30) else { return Some(WanPrefix) }
  guard self.lan_prefix is (1..<=30) else { return Some(LanPrefix) }
  guard self.port(Wan).subnet() is Some(wan) else { return Some(WanRange) }
  guard ipv4(self.gateway) is Some(gateway) &&
    gateway != wan.host &&
    wan.usable(gateway) else {
    return Some(WanGateway)
  }
  guard self.port(Lan).subnet() is Some(lan) else { return Some(LanRange) }
  // A dormant static subnet does not reserve space on the live device.
  if self.wan_mode == Static && wan.overlaps(lan) {
    return Some(NetworkOverlap)
  }
  guard ipv4(self.resolver) is Some(resolver) &&
    (self.wan_mode == Dhcp || !lan.contains(resolver)) &&
    resolver != wan.host &&
    (!wan.contains(resolver) || wan.usable(resolver)) else {
    return Some(ResolverInvalid)
  }
  if wireless is Some(radio) {
    guard radio.subnet() is Some(ap) &&
      (self.wan_mode == Dhcp || !wan.overlaps(ap)) &&
      !lan.overlaps(ap) else {
      return Some(NetworkOverlap)
    }
    if self.wan_mode == Static && ap.contains(resolver) {
      return Some(ResolverInvalid)
    }
  }
  guard ipv4(self.first) is Some(first) &&
    lan.usable(first) &&
    ipv4(self.last) is Some(last) &&
    lan.usable(last) else {
    return Some(PoolSubnet)
  }
  guard first <= last else { return Some(PoolOrder) }
  guard lan.host < first || lan.host > last else { return Some(PoolConflict) }
  // A trial can issue a lease that outlives its confirmation window.
  // Keep the address needed by a timeout or controller restart free.
  if rollback_lan is Some(previous) &&
    ipv4(previous) is Some(saved) &&
    first <= saved &&
    saved <= last {
    return Some(PoolConflict)
  }
  check_reservations(self.reservations, first, last)
}

///|
/// A client may still hold its address after the pool shrinks. Only an
/// expiry established by the device's clock releases it for management.
pub fn Settings::lease_conflict(
  self : Settings,
  leases : Array[Lease],
  epoch : UInt64?,
  existing~ : Array[AddressReservation] = [],
) -> Bool {
  leases.any(lease => {
    self.protects(lease.address, Some(lease.mac), existing~) &&
    lease.lifetime(epoch) != Expired
  })
}

///|
/// Keep the existing ten-field format for plans without fixed addresses.
pub impl @json.ToJson for Settings with fn to_json(self) {
  let fields : Map[String, Json] = {
    "wan_mode": @json.to_json(self.wan_mode),
    "wan": self.wan,
    "wan_prefix": self.wan_prefix,
    "gateway": self.gateway,
    "resolver": self.resolver,
    "lan": self.lan,
    "lan_prefix": self.lan_prefix,
    "first": self.first,
    "last": self.last,
    "allow_http": self.allow_http,
  }
  if !self.reservations.is_empty() {
    fields["reservations"] = @json.to_json(self.reservations)
  }
  Json::object(fields)
}

///|
/// Upgrade a complete six-field record as a unit. The same decoder handles
/// previous snapshots, submitted changes and saved records. Never silently
/// fill in missing fields on a partially written explicit plan.
pub impl @json.FromJson for Settings with fn from_json(data, path) {
  guard data is Object(fields) &&
    fields
    is {
      "wan": String(wan),
      "gateway": String(gateway),
      "lan": String(lan),
      "first": String(first),
      "last": String(last),
      "allow_http": allow,
      ..
    } else {
    raise path.error("invalid settings fields")
  }
  let allow_http : Bool = @json.from_json(
    allow,
    path=path.add_key("allow_http"),
  )
  let reservations : Array[AddressReservation] = match
    fields.get("reservations") {
    None => []
    Some(items) if fields.length() == 11 =>
      @json.from_json(items, path=path.add_key("reservations"))
    Some(_) => raise path.error("incomplete reservation plan")
  }
  let wan_mode : WanMode = match (fields.length(), fields.get("wan_mode")) {
    (6 | 9, None) => Static
    (10 | 11, Some(mode)) =>
      @json.from_json(mode, path=path.add_key("wan_mode"))
    _ => raise path.error("invalid WAN mode")
  }
  guard fields.length() != 11 || fields.contains("reservations") else {
    raise path.error("unexpected setting")
  }
  let (wan_prefix, lan_prefix, resolver) = match (fields.length(), fields) {
    (6, _) => (24, 24, gateway)
    (
      9
      | 10
      | 11,
      {
        "wan_prefix": upstream,
        "lan_prefix": downstream,
        "resolver": String(dns),
        ..
      },
    ) =>
      (
        @json.from_json(upstream, path=path.add_key("wan_prefix")),
        @json.from_json(downstream, path=path.add_key("lan_prefix")),
        dns,
      )
    _ => raise path.error("incomplete IPv4 plan")
  }
  {
    wan_mode,
    wan,
    wan_prefix,
    gateway,
    resolver,
    lan,
    lan_prefix,
    first,
    last,
    reservations,
    allow_http,
  }
}

///|
pub fn Settings::encode(self : Settings) -> String {
  @json.ToJson::to_json(self).stringify()
}

///|
pub fn Settings::decode(text : String) -> Settings raise {
  @json.from_json(@json.parse(text, reject_duplicate_keys=true))
}
