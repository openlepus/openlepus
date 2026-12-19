///|
/// Saved WAN intent. The lease itself is never part of the saved record.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum WanMode {
  Static
  Dhcp
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum UplinkState {
  Static
  Waiting
  Bound
  Expired
}

///|
/// Address, default route and resolver always come from a single source.
/// The DHCP deadline uses seconds since boot, independent of wall time.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct Uplink {
  state : UplinkState
  address : IPv4Interface?
  gateway : String?
  resolver : String?
  expires_at : UInt64?
}

///|
fn unavailable(state : UplinkState) -> Uplink {
  { state, address: None, gateway: None, resolver: None, expires_at: None, }
}

///|
/// A freshly selected DHCP interface has no fallback route or resolver.
pub fn Settings::initial_uplink(self : Settings) -> Uplink {
  match self.wan_mode {
    Static =>
      {
        state: Static,
        address: Some(self.port(Wan)),
        gateway: Some(self.gateway),
        resolver: Some(self.resolver),
        expires_at: None,
      }
    Dhcp => unavailable(Waiting)
  }
}

///|
/// Run every DHCP result through the same network checks as a static plan.
/// A change to another port during acquisition cannot authorize an overlap.
pub fn Settings::lease(
  self : Settings,
  address : IPv4Interface,
  gateway~ : String,
  resolver~ : String,
  expires_at~ : UInt64,
  wireless~ : IPv4Interface?,
) -> Uplink? {
  guard self.wan_mode == Dhcp else { return None }
  let plan = {
    ..self,
    wan_mode: Static,
    wan: address.address,
    wan_prefix: address.prefix,
    gateway,
    resolver,
  }
  guard plan.problem(wireless~) is None else { return None }
  Some({ ..plan.initial_uplink(), state: Bound, expires_at: Some(expires_at), })
}

///|
/// A DHCP server can grant an infinite lease. It still passes exactly the
/// same plan validation as a finite lease; None means no lease deadline.
pub fn Settings::lease_indefinite(
  self : Settings,
  address : IPv4Interface,
  gateway~ : String,
  resolver~ : String,
  wireless~ : IPv4Interface?,
) -> Uplink? {
  self
  .lease(address, gateway~, resolver~, expires_at=0UL, wireless~)
  .map(link => { ..link, expires_at: None, })
}

///|
/// Keep a previously lost lease distinct from initial discovery.
pub fn Uplink::lost(self : Uplink) -> Uplink {
  match self.state {
    Static | Waiting | Expired => self
    Bound => unavailable(Expired)
  }
}

///|
/// A stale controller cannot extend a lease by leaving its last record behind.
///
/// ```mbt check
/// test {
///   let s = { ..@model.Settings::initial(), wan_mode: Dhcp, }
///   let lease = s
///     .lease(
///       s.port(Wan),
///       gateway=s.gateway,
///       resolver=s.resolver,
///       expires_at=60UL,
///       wireless=None,
///     )
///     .unwrap()
///   assert_eq(lease.at(59UL).state, Bound)
///   assert_eq(lease.at(60UL).state, Expired)
///   assert_eq(lease.at(60UL).gateway, None)
/// }
/// ```
pub fn Uplink::at(self : Uplink, uptime : UInt64) -> Uplink {
  if self.state == Bound &&
    self.expires_at is Some(deadline) &&
    deadline <= uptime {
    self.lost()
  } else {
    self
  }
}
