///|
/// Boot profile 0 is STA, 1 is setup, 2 is the guest router,
/// and 3 is the guarded physical AP+STA trial.
/// Link 1 is the AP, 2 the uplink. Service numbers are local UDP ports,
/// with 0 reserved for forwarding. Reject unknown inputs.
pub fn permits(
  profile : Int32,
  guest : Bool,
  link : Int32,
  service : Int32,
) -> Bool where {
  proof_ensure: allowed => {
    allowed ==
    (
      (
        link == 1 &&
        (service == 67 || service == 53) &&
        (profile == 1 || (profile == 2 && guest) || (profile == 3 && !guest))
      ) ||
      (link == 1 && profile == 1 && !guest && service == 5353) ||
      (link == 2 && (profile == 0 || profile == 3) && !guest && service == 5353) ||
      (
        link == 2 &&
        service == 68 &&
        (profile == 0 || (profile == 2 && guest) || (profile == 3 && !guest))
      ) ||
      (
        service == 0 &&
        (link == 1 || link == 2) &&
        ((profile == 2 && guest) || (profile == 3 && !guest))
      )
    )
  },
} {
  let lab = if guest { profile == 2 } else { profile == 3 }
  if link == 1 {
    ((profile == 1 || lab) && (service == 67 || service == 53)) ||
    (profile == 1 && !guest && service == 5353) ||
    (lab && service == 0)
  } else if link == 2 {
    ((profile == 0 || lab) && service == 68) ||
    ((profile == 0 || lab) && !guest && service == 5353) ||
    (lab && service == 0)
  } else {
    false
  }
}

///|
/// Only admit another unicast host on the station's current IPv4 subnet.
pub fn station_peer(src : UInt32, ip : UInt32, mask : UInt32) -> Bool {
  mask != 0U &&
  ip != 0U &&
  src != ip &&
  src < 0xe0000000U &&
  (src & mask) == (ip & mask) &&
  (src & mask) != src &&
  (src | mask) != 0xffffffffU
}

///|
/// Compare the common prefix with the fixed downstream 192.0.2.0/24.
/// No lease leaves the offline hotspot available.
pub fn hotspot_overlap(ip : UInt32, mask : UInt32) -> Bool {
  ip != 0U && ((ip ^ 0xc0000200U) & mask & 0xffffff00U) == 0U
}
