///|
priv enum LeaseEvent {
  Ack(
    @model.IPv4Interface,
    gateway~ : String,
    resolver~ : String,
    alternate~ : String?,
    expires_at~ : UInt64?,
    ntp~ : String?,
  )
  Invalid
}

///|
/// A quiet inbox preserves option 42 for the lifetime of the accepted lease.
fn lease_ntp(
  event : LeaseEvent?,
  next : @model.Uplink,
  previous : String?,
) -> String? {
  guard next.state == Bound else { return None }
  match event {
    Some(Ack(_, ntp~, ..)) => ntp
    None => previous
    _ => None
  }
}

///|
/// A lease renewal that changes only the deadline is a publication, not a
/// network restart. Invalid results require fresh discovery, never fallback
/// to the inactive static fields.
fn lease_transition(
  settings : @model.Settings,
  current : @model.Uplink,
  event : LeaseEvent?,
  now : UInt64,
  wireless : @model.IPv4Interface?,
  previous~ : String? = None,
) -> (@model.Uplink, String?, Bool) {
  guard settings.wan_mode == Dhcp else {
    return (settings.initial_uplink(), None, false)
  }
  match event {
    Some(Ack(port, gateway~, resolver~, alternate~, expires_at~, ..)) => {
      guard (
          expires_at is None || (expires_at is Some(deadline) && deadline > now)
        ) &&
        validated_lease(settings, port, gateway, resolver, expires_at, wireless)
        is Some(link) else {
        return (current.lost(), None, true)
      }
      // A secondary must pass the same subnet, address and interface
      // checks as the primary. Its absence revokes any previous choice.
      let backup = match alternate {
        Some(ip) if ip != resolver &&
          validated_lease(settings, port, gateway, ip, expires_at, wireless)
          is Some(_) => Some(ip)
        _ => None
      }
      (link, backup, false)
    }
    Some(Invalid) => (current.lost(), None, true)
    None => {
      let active = current.at(now)
      (
        active,
        if active.state == Bound {
          previous
        } else {
          None
        },
        active != current,
      )
    }
  }
}

///|
fn validated_lease(
  settings : @model.Settings,
  port : @model.IPv4Interface,
  gateway : String,
  resolver : String,
  expires_at : UInt64?,
  wireless : @model.IPv4Interface?,
) -> @model.Uplink? {
  match expires_at {
    Some(deadline) =>
      settings.lease(port, gateway~, resolver~, expires_at=deadline, wireless~)
    None => settings.lease_indefinite(port, gateway~, resolver~, wireless~)
  }
}
