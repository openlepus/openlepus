///|
/// Only a single connected prefix may accompany the checked default.
/// route_cleanup validates the shape of each route before this comparison.
fn connected_prefix(
  routes : Array[@route.Event],
  index : Int32,
  address : @model.IPv4Interface,
) -> Bool raise {
  let expected = address.network()
  let mut found = false
  for event in routes {
    if event is @route.RouteChanged(item, deleted=false) &&
      item.family == 2 &&
      item.table == 254U &&
      item.output_interface == Some(index.reinterpret_as_uint()) &&
      item.destination_prefix != 0 {
      guard !found &&
        item.destination is Some(ip) &&
        "\{ip}/\{item.destination_prefix}" == expected else {
        return false
      }
      found = true
    }
  }
  found
}

///|
pub async fn static_ports_match(
  wan : String,
  uplink : @model.IPv4Interface,
  lan : String,
  lan_address : @model.IPv4Interface,
  gateway : String,
) -> Bool {
  guard @model.ipv4_bytes(gateway) is Some(bytes) else {
    fail("invalid gateway")
  }
  ports_match(wan, lan, lan_address, fixed=(uplink, bytes))
}

///|
/// A fresh DHCP client must discard the old uplink. Check that its state
/// can be cleaned independently without claiming any previous WAN grant.
/// When confirming an unbound trial, cleanup must already be complete.
pub async fn lan_matches(
  wan : String,
  lan : String,
  lan_address : @model.IPv4Interface,
  require_empty_wan~ : Bool = false,
) -> Bool {
  ports_match(wan, lan, lan_address, require_empty_wan~)
}

///|
/// Resolve both names again after reading the routes. Malformed state or
/// a foreign default must fail before either path can be retained.
async fn ports_match(
  wan : String,
  lan : String,
  lan_address : @model.IPv4Interface,
  fixed? : (@model.IPv4Interface, Bytes),
  require_empty_wan~ : Bool = false,
) -> Bool {
  let links = dump(@route.Links, 60U)
  let w = find_interface(links, wan)
  let l = find_interface(links, lan)
  guard w != l else { fail("ambiguous ports") }
  let addresses = dump(@route.Addresses, 61U)
  let routes = dump(@route.Routes, 62U)
  let default_ok = if fixed is Some((_, gateway)) {
    gateway_matches(routes, w, gateway)
  } else {
    let defaults = owned_defaults(routes, w)
    !require_empty_wan || defaults.is_empty()
  }
  let lan_defaults = route_cleanup(routes, l)
  let wan_addresses = address_cleanup(addresses, w)
  let lan_addresses = address_cleanup(addresses, l)
  let current = dump(@route.Links, 63U)
  guard find_interface(current, wan) == w && find_interface(current, lan) == l else {
    fail("ports changed during observation")
  }
  guard default_ok &&
    lan_defaults.is_empty() &&
    link_is_up(current, wan, w) &&
    link_is_up(current, lan, l) &&
    lan_addresses ==
    [@core_netlink.DeleteAddress(l, lan_address.bytes(), lan_address.prefix)] &&
    connected_prefix(routes, l, lan_address) else {
    return false
  }
  guard fixed is Some((uplink, _)) else {
    return !require_empty_wan || wan_addresses.is_empty()
  }
  wan_addresses ==
  [@core_netlink.DeleteAddress(w, uplink.bytes(), uplink.prefix)] &&
  connected_prefix(routes, w, uplink)
}
