///|
extern "C" fn fixture_guard() -> Int32 = "openlepus_netlink_fixture_guard"

///|
async fn main {
  guard fixture_guard() == 0 &&
    @fs.read_text("/proc/cmdline")
    .trim()
    .split(" ")
    .any(token => token == "OPENLEPUS_NETLINK_FIXTURE=1") else {
    fail("dedicated netlink guest required")
  }
  let links = @netlink.dump(@route.Links, 1U)
  let matches = links.filter_map(event => {
    match event {
      @route.LinkChanged(link, deleted=false) if link.name == Some("eth0") =>
        Some(link.index)
      _ => None
    }
  })
  guard matches is [index] && index > 0 else { fail("missing guest interface") }
  let others = links.filter_map(event => {
    match event {
      @route.LinkChanged(link, deleted=false) if link.name == Some("eth1") =>
        Some(link.index)
      _ => None
    }
  })
  guard others is [other] && other > 0 && other != index else {
    fail("missing second guest interface")
  }
  let address = b"\xc0\x00\x02\x02"
  let gateway = b"\xc0\x00\x02\x01"
  let untouched = b"\xc6\x33\x64\x02"
  guard @netlink.mutate(@model_netlink.LinkUp(other), 10U) is Applied else {
    fail("second link up rejected")
  }
  guard @netlink.mutate(@model_netlink.AddAddress(other, untouched, 24), 11U)
    is Applied else {
    fail("second address rejected")
  }
  guard @netlink.mutate(@model_netlink.LinkUp(index), 2U) is Applied else {
    fail("link up rejected")
  }
  guard @netlink.mutate(@model_netlink.AddAddress(index, address, 24), 3U)
    is Applied else {
    fail("address rejected")
  }
  guard @netlink.mutate(@model_netlink.AddAddress(index, address, 24), 4U)
    is Rejected(_) else {
    fail("duplicate address accepted")
  }
  let addresses = @netlink.dump(@route.Addresses, 5U)
  guard addresses.any(event => {
    match event {
      @route.AddressChanged(item, deleted=false) =>
        item.index == index.reinterpret_as_uint() &&
        item.local_address == Some("192.0.2.2") &&
        item.prefix_length == 24
      _ => false
    }
  }) else {
    fail("address not observed")
  }
  guard @netlink.mutate(@model_netlink.ReplaceDefaultRoute(index, gateway), 6U)
    is Applied else {
    fail("route rejected")
  }
  let routes = @netlink.dump(@route.Routes, 7U)
  guard routes.any(event => {
    match event {
      @route.RouteChanged(item, deleted=false) =>
        item.destination_prefix == 0 &&
        item.gateway == Some("192.0.2.1") &&
        item.output_interface == Some(index.reinterpret_as_uint())
      _ => false
    }
  }) else {
    fail("route not observed")
  }
  guard @netlink.mutate(@model_netlink.DeleteDefaultRoute(index, gateway), 12U)
    is Applied else {
    fail("route removal rejected")
  }
  let after_route = @netlink.dump(@route.Routes, 13U)
  guard !after_route.any(event => {
    match event {
      @route.RouteChanged(item, deleted=false) =>
        item.destination_prefix == 0 &&
        item.gateway == Some("192.0.2.1") &&
        item.output_interface == Some(index.reinterpret_as_uint())
      _ => false
    }
  }) else {
    fail("route survived removal")
  }
  guard after_route.any(event => {
    match event {
      @route.RouteChanged(item, deleted=false) =>
        item.destination == Some("198.51.100.0") &&
        item.destination_prefix == 24 &&
        item.output_interface == Some(other.reinterpret_as_uint())
      _ => false
    }
  }) else {
    fail("unrelated route changed")
  }
  guard @netlink.mutate(@model_netlink.DeleteAddress(index, address, 24), 8U)
    is Applied else {
    fail("address removal rejected")
  }
  let after = @netlink.dump(@route.Addresses, 9U)
  guard !after.any(event => {
    match event {
      @route.AddressChanged(item, deleted=false) =>
        item.index == index.reinterpret_as_uint() &&
        item.local_address == Some("192.0.2.2")
      _ => false
    }
  }) else {
    fail("address survived removal")
  }
  guard after.any(event => {
    match event {
      @route.AddressChanged(item, deleted=false) =>
        item.index == other.reinterpret_as_uint() &&
        item.local_address == Some("198.51.100.2")
      _ => false
    }
  }) else {
    fail("unrelated interface changed")
  }
  guard @netlink.mutate(@model_netlink.LinkDown(index), 14U) is Applied else {
    fail("link down rejected")
  }
  let final_links = @netlink.dump(@route.Links, 15U)
  guard final_links.any(event => {
      match event {
        @route.LinkChanged(link, deleted=false) =>
          link.index == index && (link.flags & 1U) == 0U
        _ => false
      }
    }) &&
    final_links.any(event => {
      match event {
        @route.LinkChanged(link, deleted=false) =>
          link.index == other && (link.flags & 1U) == 1U
        _ => false
      }
    }) else {
    fail("link state or isolation mismatch")
  }
  println("NETLINK MUTATION: PASS")
}
