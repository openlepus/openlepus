///|
/// Only the router's WAN subprocess has this environment marker. In the
/// radio namespace the lab station still uses the peer's normal callback.
const WAN_CLIENT_ID = "OPENLEPUS_WAN_CLIENT_ID"

///|
const WAN_INTERFACE = "OPENLEPUS_WAN_INTERFACE"

///|
const WAN_NOTICE = "openlepus-wan "

///|
#derive(ToJson, FromJson)
priv enum LeaseEvent {
  Ack(
    @model.IPv4Interface,
    gateway~ : String,
    resolver~ : String,
    alternate~ : String?,
    expires_at~ : UInt64,
    ntp~ : String?,
  )
  Nak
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
/// Preserve preference order in one option (RFC 2132 §3.8). Keep at most
/// the first two addresses, never append fields from an earlier renewal.
fn addresses(value : String?) -> (String, String?)? {
  guard value is Some(list) else { return None }
  let mut first = None
  for ip in list.split(" ") {
    if !ip.is_empty() {
      if first is Some(primary) {
        return Some((primary, Some(ip.to_owned())))
      }
      first = Some(ip.to_owned())
    }
  }
  first.map(ip => (ip, None))
}

///|
/// BusyBox sends Ethernet type 1 followed by this port's MAC as option 61.
/// Some servers do not echo it. Reject a mismatched echo when present.
fn lease_event(
  action : String,
  get : (String) -> String?,
  now : UInt64,
) -> LeaseEvent? {
  guard get(WAN_CLIENT_ID) is Some(id) &&
    get(WAN_INTERFACE) is Some(dev) &&
    @ports.accepts_wan(dev, get("OPENLEPUS_LAN")) &&
    (dev != "wan" || get("OPENLEPUS_WAN") == Some(dev)) &&
    get("interface") == Some(dev) else {
    return None
  }
  if get("opt61") is Some(echo) && echo.to_lower() != id {
    return None
  }
  match action {
    "nak" => Some(Nak)
    "bound" | "renew" => {
      guard get("ip") is Some(ip) &&
        get("subnet") is Some(mask) &&
        @model.IPv4Interface::from_mask(ip, mask) is Some(port) &&
        addresses(get("router")) is Some((gateway, _)) &&
        addresses(get("dns")) is Some((resolver, alternate)) &&
        get("lease") is Some(duration) else {
        return Some(Invalid)
      }
      let seconds = @string.parse_uint64(duration, radix=10) catch {
        _ => return Some(Invalid)
      }
      guard seconds > 0UL &&
        seconds <= 0xffffffffUL &&
        seconds.to_string() == duration else {
        return Some(Invalid)
      }
      Some(
        Ack(
          port,
          gateway~,
          resolver~,
          alternate~,
          expires_at=now + seconds,
          ntp=get("ntpsrv"),
        ),
      )
    }
    // udhcpc also reports "deconfig" before discovery and when it gives up
    // rebinding early. Only a NAK or the actual deadline revokes a lease.
    _ => None
  }
}

///|
/// A callback writes to its parent's private pipe. It never modifies an
/// interface, a route, a resolver file or the current owner's public record.
pub async fn wan_callback(action : String) -> Unit {
  if lease_event(action, @env.get_env_var, @metrics.uptime_seconds())
    is Some(event) {
    println(WAN_NOTICE + @json.to_json(event).stringify())
  }
}

///|
/// Each process owns a separate single-slot inbox. Retired readers cannot
/// overwrite another generation, even if a callback outlives its parent.
priv struct LeaseInbox {
  mut pending : LeaseEvent?
}

///|
fn LeaseInbox::receive(self : LeaseInbox, line : String) -> Unit {
  guard line.strip_prefix(WAN_NOTICE) is Some(payload) else { return }
  let event : LeaseEvent = @json.from_json(
    @json.parse(payload, reject_duplicate_keys=true),
  ) catch {
    _ => return
  }
  self.pending = Some(event)
}

///|
fn LeaseInbox::take(self : LeaseInbox) -> LeaseEvent? {
  let event = self.pending
  self.pending = None
  event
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
      guard expires_at > now &&
        settings.lease(port, gateway~, resolver~, expires_at~, wireless~)
        is Some(link) else {
        return (current.lost(), None, true)
      }
      // A secondary must pass the same subnet, address and interface
      // checks as the primary. Its absence revokes any previous choice.
      let backup = match alternate {
        Some(ip) if ip != resolver &&
          settings.lease(port, gateway~, resolver=ip, expires_at~, wireless~)
          is Some(_) => Some(ip)
        _ => None
      }
      (link, backup, false)
    }
    Some(Nak) => (current.lost(), None, false)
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
