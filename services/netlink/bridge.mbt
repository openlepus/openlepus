///|
/// The R3 network controller owns these four switch ports. Keep the first
/// jack's gateway identity even when another jack has a lower MAC.
let copper : Array[String] = ["lan0", "lan1", "lan2", "lan3"]

///|
fn master(link : @route.Link) -> Int32? raise {
  guard @wire.find_attribute(link.attributes, 10) is Some(attr) else {
    return None
  }
  guard attr.payload.length() == 4 else { fail("invalid master") }
  Some(@wire.i32(attr.payload, 0))
}

///|
/// Plan from one complete snapshot. Never steal a port or adopt a bridge
/// with a foreign member. After creation we must resolve the new ifindex.
fn bridge_plan(
  events : Array[@route.Event],
) -> Array[@core_netlink.Mutation] raise {
  let links : Map[String, @route.Link] = Map([])
  for event in events {
    if event is @route.LinkChanged(link, deleted=false) {
      guard link.name is Some(name) && link.index > 0 && !links.contains(name) else {
        fail("ambiguous bridge inventory")
      }
      links[name] = link
    }
  }
  guard copper.all(name => links.contains(name)) &&
    @wire.find_attribute(links["lan0"].attributes, 1) is Some(mac) else {
    fail("missing copper port or gateway identity")
  }
  guard links.get("br-lan") is Some(bridge) else {
    for name in copper {
      guard master(links[name]) is None else { fail("port already assigned") }
    }
    return [CreateLanBridge(mac.payload)]
  }
  guard master(bridge) is None &&
    has_address(events, bridge.index, mac.payload) &&
    @wire.find_attribute(bridge.attributes, 18) is Some(info) &&
    verified_bridge(info.payload) else {
    fail("unexpected LAN bridge")
  }
  for name, link in links {
    if !copper.contains(name) && master(link) == Some(bridge.index) {
      fail("unexpected LAN member")
    }
  }
  let changes : Array[@core_netlink.Mutation] = []
  for name in copper {
    let port = links[name]
    match master(port) {
      None => changes.push(JoinBridge(port.index, bridge.index))
      Some(index) if index == bridge.index => ()
      _ => fail("foreign LAN master")
    }
    if (port.flags & 1U) == 0U {
      changes.push(LinkUp(port.index))
    }
  }
  changes
}

///|
/// Reobserve after each phase, including restart after a partial setup.
/// The regular LAN activation owns the bridge's address and IFF_UP.
pub async fn prepare_r3_bridge() -> Unit {
  for phase in 0..<3 {
    let changes = bridge_plan(dump(@route.Links, 40U))
    if changes.is_empty() {
      return
    }
    guard phase < 2 else { fail("LAN bridge did not converge") }
    for change in changes {
      apply(change, 41U)
    }
  }
}

///|
/// Older rtnetlink dumps can omit the nested flag on IFLA_LINKINFO.
/// Require an explicit filtering bridge so the switch has a VLAN table.
fn verified_bridge(payload : Bytes) -> Bool raise {
  let attrs = @wire.decode_attributes(payload)
  guard @wire.find_attribute(attrs, 1) is Some(kind) &&
    @wire.cstring(kind.payload) == "bridge" &&
    @wire.find_attribute(attrs, 2) is Some(data) &&
    @wire.find_attribute(@wire.decode_attributes(data.payload), 7)
    is Some(filter) else {
    return false
  }
  filter.payload == b"\x01"
}
