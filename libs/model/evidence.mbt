///|
/// A reply establishes reachability only to the target that answered.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum Reachability {
  Reply
  NoReply
  Unverified
}

///|
/// The target and observation time travel with the ping result so a change
/// of gateway cannot inherit evidence about the previous next hop.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct GatewayPing {
  target : String
  at : UInt64
  result : Reachability
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum RadioSource {
  Inventory
  AccessPoint
}

///|
/// Disabled requires an intentional shutdown. An enabled AP that is known
/// to be down is unready. A failed check cannot establish either result.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum RadioState {
  Absent
  Disabled
  Ready
  Unready
  Unknown
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct RadioObservation {
  source : RadioSource
  at : UInt64
  state : RadioState
  /// A successful station query can return an empty list.
  stations_known : Bool
}

///|
/// All observation times are whole seconds since device boot. A successful
/// read of the wired DHCP table also samples the device's wall clock for
/// comparison with dnsmasq's absolute expiry times. No clock means no read.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct NetworkEvidence {
  sampled_at : UInt64
  gateway_ping : GatewayPing?
  internet : Reachability
  radio : RadioObservation?
  wired_dhcp_epoch : UInt64?
}

///|
#derive(Eq, Debug)
pub(all) enum Freshness {
  Fresh(UInt64)
  Stale(UInt64)
  Unknown
}

///|
/// Local checks and upstream results expire after two missed 3 s windows.
pub const EVIDENCE_LIFETIME_SECONDS = 6UL

///|
/// A gateway attempt normally completes every two to three seconds.
/// Expire live probe results after two missed three-second windows.
/// A network-only event can be newer than the last host uptime tick.
///
/// ```mbt check
/// test {
///   let sample : @model.NetworkEvidence = {
///     sampled_at: 42UL,
///     gateway_ping: None,
///     internet: Unverified,
///     radio: None,
///     wired_dhcp_epoch: None,
///   }
///   assert_eq(sample.freshness(40UL, 41UL), Fresh(2UL))
///   assert_eq(sample.freshness(40UL, 46UL), Stale(6UL))
/// }
/// ```
pub fn NetworkEvidence::freshness(
  self : NetworkEvidence,
  at : UInt64,
  uptime : UInt64,
  lifetime~ : UInt64 = EVIDENCE_LIFETIME_SECONDS,
) -> Freshness {
  guard at <= self.sampled_at else { return Unknown }
  let age = self.sampled_at.max(uptime) - at
  if age >= lifetime {
    Stale(age)
  } else {
    Fresh(age)
  }
}

///|
/// A retained observation may explain a stale reading. It cannot supply
/// a current result or move to a different target.
///
/// ```mbt check
/// test {
///   let sample : @model.NetworkEvidence = {
///     sampled_at: 12UL,
///     internet: Unverified,
///     radio: None,
///     wired_dhcp_epoch: None,
///     gateway_ping: Some({ target: "192.0.2.1", at: 11UL, result: Reply, }),
///   }
///   assert_eq(sample.gateway("192.0.2.1", 12UL), (Reply, Fresh(1UL)))
///   assert_eq(sample.gateway("192.0.2.2", 12UL), (Unverified, Unknown))
/// }
/// ```
pub fn NetworkEvidence::gateway(
  self : NetworkEvidence,
  address : String,
  uptime : UInt64,
) -> (Reachability, Freshness) {
  guard self.gateway_ping is Some(ping) && ping.target == address else {
    return (Unverified, Unknown)
  }
  let age = self.freshness(ping.at, uptime)
  (if age is Fresh(_) { ping.result } else { Unverified }, age)
}

///|
/// A configuration in flight can have stopped the previously observed AP.
/// Keep its timestamp for display, but withhold live readiness and stations.
///
/// ```mbt check
/// test {
///   let sample : @model.NetworkEvidence = {
///     sampled_at: 4UL,
///     gateway_ping: None,
///     internet: Unverified,
///     radio: Some({
///       source: AccessPoint,
///       state: Ready,
///       at: 3UL,
///       stations_known: true,
///     }),
///     wired_dhcp_epoch: None,
///   }
///   assert_eq(sample.radio_state(Some(Current), None, 4UL), (Ready, Fresh(1UL)))
///   assert_eq(
///     sample.radio_state(Some(Current), Some(Apply), 4UL),
///     (Unknown, Fresh(1UL)),
///   )
/// }
/// ```
pub fn NetworkEvidence::radio_state(
  self : NetworkEvidence,
  controller : ControllerState?,
  request : TrialAction?,
  uptime : UInt64,
) -> (RadioState, Freshness) {
  guard self.radio is Some(radio) else { return (Unknown, Unknown) }
  let age = self.freshness(radio.at, uptime)
  if controller == Some(Current) && request != Some(Apply) && age is Fresh(_) {
    (radio.state, age)
  } else {
    (Unknown, age)
  }
}

///|
/// The current protocol carries no public internet probe. Reject claims
/// without a source and contradictory radio observations.
fn NetworkEvidence::valid(self : NetworkEvidence) -> Bool {
  guard self.internet == Unverified else { return false }
  guard self.radio is Some(radio) else { return true }
  guard !radio.stations_known || radio.state == Ready else { return false }
  match radio.source {
    Inventory => radio.state is (Absent | Unknown)
    AccessPoint => radio.state != Absent
  }
}

///|
/// Only the router's DHCP clock can establish a lease's remaining time.
/// None of these states establishes whether the client is online.
#derive(Eq, Debug)
pub(all) enum LeaseLifetime {
  Remaining(UInt64)
  Expired
  Unlimited
  Unknown
}

///|
/// ```mbt check
/// test {
///   let lease : @model.Lease = {
///     name: "",
///     mac: "02:00:00:00:00:01",
///     address: "10.42.0.100",
///     expires: "50",
///   }
///   assert_eq(lease.lifetime(Some(50UL)), Expired)
/// }
/// ```
pub fn Lease::lifetime(self : Lease, epoch : UInt64?) -> LeaseLifetime {
  guard epoch is Some(now) else { return Unknown }
  let end = counter(self.expires) catch { _ => return Unknown }
  if end == 0UL {
    Unlimited
  } else if end <= now {
    Expired
  } else {
    Remaining(end - now)
  }
}

///|
/// Compare identifiers from DHCP and the AP without counting case variants.
///
/// ```mbt check
/// test {
///   assert_eq(@model.mac_address("02:00:00:00:00:AB"), Some("02:00:00:00:00:ab"))
/// }
/// ```
pub fn mac_address(value : StringView) -> String? {
  guard value.length() == 17 &&
    value
    .split(":")
    .all(octet => {
      octet.length() == 2 && octet.iter().all(c => c.is_ascii_hexdigit())
    }) else {
    return None
  }
  Some(value.to_lower().to_owned())
}
