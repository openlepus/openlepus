///|
/// Plan only addresses on the selected interface. An unsupported family or
/// point-to-point address fails before any mutation rather than being ignored.
fn address_cleanup(
  events : Array[@route.Event],
  index : Int32,
) -> Array[@core_netlink.Mutation] raise {
  let changes : Array[@core_netlink.Mutation] = []
  for event in events {
    if event is @route.AddressChanged(item, deleted=false) &&
      item.index == index.reinterpret_as_uint() {
      guard item.family == 2 &&
        item.prefix_length is (1..<=32) &&
        item.local_address is Some(host) &&
        (item.address is None || item.address == Some(host)) &&
        @model.ipv4_bytes(host) is Some(bytes) &&
        changes.length() < 64 else {
        fail("unsupported interface address")
      }
      let change = @core_netlink.DeleteAddress(index, bytes, item.prefix_length)
      guard !changes.contains(change) else {
        fail("duplicate interface address")
      }
      changes.push(change)
    }
  }
  changes
}

///|
/// RTNH_F_LINKDOWN is a kernel observation of carrier, not a different route
/// owner. It can appear on both routes while the WAN cable is disconnected.
fn supported_route_flags(flags : UInt32) -> Bool {
  flags == 0U || flags == 16U
}

///|
/// Kernel connected routes disappear when their addresses are removed. Only
/// a plain, main-table default matching the controller's expected route shape
/// is deleted directly. This relies on the device's single WAN route writer:
/// the kernel's route protocol does not identify the process that created it.
/// Unknown routes on this interface fail closed before any change.
fn route_cleanup(
  events : Array[@route.Event],
  index : Int32,
) -> Array[@core_netlink.Mutation] raise {
  let changes : Array[@core_netlink.Mutation] = []
  for event in events {
    if event is @route.RouteChanged(item, deleted=false) &&
      item.family == 2 &&
      item.table == 254U &&
      route_uses_interface(item, index) {
      if item.destination_prefix != 0 {
        guard item.protocol == 2 &&
          item.scope == 253 &&
          item.route_type == 1 &&
          item.source_prefix == 0 &&
          item.tos == 0 &&
          supported_route_flags(item.flags) &&
          item.destination is Some(_) &&
          item.gateway is None else {
          fail("unsupported non-connected WAN route")
        }
        continue
      }
      guard item.protocol == 3 &&
        item.scope == 0 &&
        item.route_type == 1 &&
        item.destination is None &&
        item.source_prefix == 0 &&
        item.tos == 0 &&
        supported_route_flags(item.flags) &&
        (item.priority is None || item.priority == Some(0U)) &&
        item.gateway is Some(gateway) &&
        @model.ipv4_bytes(gateway) is Some(bytes) &&
        item.attributes.all(attr => attr.kind() is (4 | 5 | 6 | 15)) &&
        changes.is_empty() else {
        fail("unsupported default WAN route")
      }
      changes.push(@core_netlink.DeleteDefaultRoute(index, bytes))
    }
  }
  changes
}

///|
fn route_uses_interface(item : @route.Route, index : Int32) -> Bool raise {
  // RTA_NH_ID refers to a separate nexthop object, so its interface cannot be
  // established from this route dump. Never guess that it is unrelated.
  guard !item.attributes.any(attr => attr.kind() == 30) else {
    fail("indirect WAN route cannot be assessed")
  }
  guard !item.next_hops().any(hop => hop.index == index) else {
    fail("multipath WAN route is unsupported")
  }
  item.output_interface == Some(index.reinterpret_as_uint())
}

///|
fn wan_route_present(events : Array[@route.Event], index : Int32) -> Bool raise {
  for event in events {
    if event is @route.RouteChanged(item, deleted=false) &&
      item.family == 2 &&
      item.table == 254U &&
      route_uses_interface(item, index) {
      return true
    }
  }
  false
}

///|
/// Replacing a metric-zero default can otherwise replace another interface's
/// route. Refuse a default on another interface before sending any mutation.
fn owned_defaults(
  events : Array[@route.Event],
  index : Int32,
) -> Array[@core_netlink.Mutation] raise {
  let routes = route_cleanup(events, index)
  for event in events {
    if event is @route.RouteChanged(item, deleted=false) &&
      item.family == 2 &&
      item.table == 254U &&
      item.destination_prefix == 0 {
      guard route_uses_interface(item, index) else {
        fail("default route belongs to another interface")
      }
    }
  }
  routes
}

///|
fn gateway_matches(
  events : Array[@route.Event],
  index : Int32,
  gateway : Bytes,
) -> Bool raise {
  owned_defaults(events, index) ==
  [@core_netlink.DeleteDefaultRoute(index, gateway)]
}

///|
/// A preceding deletion can remove another address or route automatically.
/// On a rejected or uncertain deletion, observe before deciding whether the
/// desired absence has already been achieved. Cancellation always propagates.
async fn remove_observed(
  change : @core_netlink.Mutation,
  sequence : UInt32,
  remaining : async () -> Array[@core_netlink.Mutation],
) -> Unit {
  remove_with(change, sequence, apply, remaining)
}

///|
async fn remove_with(
  change : @core_netlink.Mutation,
  sequence : UInt32,
  execute : async (@core_netlink.Mutation, UInt32) -> Unit,
  remaining : async () -> Array[@core_netlink.Mutation],
) -> Unit {
  execute(change, sequence) catch {
    err if @async.is_being_cancelled() => raise err
    err => if remaining().contains(change) { raise err }
  }
}

///|
/// Delete the selected interface's IPv4 addresses and verify the result. The
/// caller's existing restore path owns recovery after any partial failure.
pub async fn clear_ipv4(name : String) -> Unit {
  let index = find_interface(dump(@route.Links, 30U), name)
  let changes = address_cleanup(dump(@route.Addresses, 31U), index)
  for change in changes {
    remove_observed(change, 32U, () => {
      address_cleanup(dump(@route.Addresses, 35U), index)
    })
  }
  guard find_interface(dump(@route.Links, 33U), name) == index &&
    address_cleanup(dump(@route.Addresses, 34U), index).is_empty() else {
    fail("interface address removal could not be verified")
  }
}

///|
/// The WAN owner clears its supported default route and IPv4 addresses. It
/// observes and validates the entire plan before the first mutation.
pub async fn clear_wan(name : String) -> Unit {
  let index = find_interface(dump(@route.Links, 40U), name)
  let routes = route_cleanup(dump(@route.Routes, 41U), index)
  let addresses = address_cleanup(dump(@route.Addresses, 42U), index)
  for change in routes {
    remove_observed(change, 43U, () => {
      route_cleanup(dump(@route.Routes, 48U), index)
    })
  }
  for change in addresses {
    remove_observed(change, 44U, () => {
      address_cleanup(dump(@route.Addresses, 49U), index)
    })
  }
  guard find_interface(dump(@route.Links, 45U), name) == index &&
    address_cleanup(dump(@route.Addresses, 46U), index).is_empty() &&
    !wan_route_present(dump(@route.Routes, 47U), index) else {
    fail("WAN cleanup could not be verified")
  }
}

///|
/// Set the main-table default route and read it back from the kernel.
pub async fn set_gateway(name : String, gateway : String) -> Unit {
  guard @model.ipv4_bytes(gateway) is Some(bytes) &&
    bytes[0] > b'\x00' &&
    bytes[0] != b'\x7f' &&
    bytes[0] < b'\xe0' else {
    fail("invalid gateway")
  }
  let index = find_interface(dump(@route.Links, 50U), name)
  if !gateway_matches(dump(@route.Routes, 54U), index, bytes) {
    apply(@core_netlink.ReplaceDefaultRoute(index, bytes), 51U)
    guard gateway_matches(dump(@route.Routes, 52U), index, bytes) else {
      fail("WAN default route could not be verified")
    }
  }
  guard find_interface(dump(@route.Links, 53U), name) == index else {
    fail("WAN default route could not be verified")
  }
}
