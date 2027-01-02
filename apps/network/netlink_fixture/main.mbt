///|
async fn main {
  guard @fixture.mount_proc() &&
    @fs.read_text("/proc/cmdline")
    .trim()
    .split(" ")
    .any(token => token == "OPENLEPUS_NETLINK_FIXTURE=1") else {
    fail("dedicated netlink guest required")
  }
  assert_false(@netlink.ipv4_table_present("router"))
  check_policy()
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
  @netlink.bring_up("eth1")
  @netlink.configure_ipv4("eth1", { address: "198.51.100.2", prefix: 24, })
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
  @netlink.configure_ipv4("eth0", { address: "192.0.2.2", prefix: 24, })
  guard @netlink.mutate(
      @model_netlink.AddAddress(index, b"\xc0\x00\x02\x03", 24),
      17U,
    )
    is Applied else {
    fail("secondary address rejected")
  }
  @netlink.set_gateway("eth1", "198.51.100.1")
  let denied = try {
    @netlink.set_gateway("eth0", "192.0.2.1")
    false
  } catch {
    _ => true
  }
  guard denied else {
    fail("another interface's default route was replaceable")
  }
  let other_routes = @netlink.dump(@route.Routes, 18U)
  guard other_routes.any(event => {
    match event {
      @route.RouteChanged(item, deleted=false) =>
        item.destination_prefix == 0 &&
        item.gateway == Some("198.51.100.1") &&
        item.output_interface == Some(other.reinterpret_as_uint())
      _ => false
    }
  }) else {
    fail("unrelated default route was not retained")
  }
  guard @netlink.mutate(
      @model_netlink.DeleteDefaultRoute(other, b"\xc6\x33\x64\x01"),
      19U,
    )
    is Applied else {
    fail("test default route removal failed")
  }
  @netlink.set_gateway("eth0", "192.0.2.1")
  async fn retained_lan(prefix : Int32, empty : Bool) -> Bool {
    @netlink.lan_matches(
      "eth0",
      "eth1",
      { address: "198.51.100.2", prefix, },
      require_empty_wan=empty,
    )
  }
  async fn retained(gateway : String) -> Bool {
    @netlink.static_ports_match(
      "eth0",
      { address: "192.0.2.2", prefix: 24, },
      "eth1",
      { address: "198.51.100.2", prefix: 24, },
      gateway,
    )
  }
  assert_false(retained("192.0.2.1"))
  assert_true(
    @netlink.mutate(
      @model_netlink.DeleteAddress(index, b"\xc0\x00\x02\x03", 24),
      20U,
    )
    is Applied,
  )
  assert_true(retained("192.0.2.1"))
  assert_false(retained("192.0.2.254"))
  assert_true(retained_lan(24, false))
  assert_false(retained_lan(25, false))
  assert_false(retained_lan(24, true))
  @netlink.clear_wan("eth0")
  assert_false(retained("192.0.2.1"))
  assert_true(retained_lan(24, false))
  assert_true(retained_lan(24, true))
  @netlink.clear_wan("eth0") // cleanup is safe to repeat after interruption
  let retained_routes = @netlink.dump(@route.Routes, 16U)
  guard retained_routes.any(event => {
    match event {
      @route.RouteChanged(item, deleted=false) =>
        item.destination == Some("198.51.100.0") &&
        item.output_interface == Some(other.reinterpret_as_uint())
      _ => false
    }
  }) else {
    fail("WAN cleanup removed an unrelated route")
  }
  @netlink.clear_ipv4("eth1")
  assert_false(retained_lan(24, false))
  @netlink.clear_ipv4("eth1")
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

///|
/// This isolated guest has no nft binary. A table can keep its name while
/// its rules drift. A failed replacement must leave both tables intact.
async fn check_policy() -> Unit {
  let router : @netlink.Policy = Router(
    input=[
      { matches: [Ingress("lo")], decision: Accept, },
      { matches: [EstablishedOrRelated], decision: Accept, },
      { matches: [Ingress("eth0"), UdpSource(67), Udp(68)], decision: Accept, },
      {
        matches: [Ingress("eth0"), Destination("10.42.0.1"), Tcp(443)],
        decision: Accept,
      },
      { matches: [Ingress("eth0"), Icmp], decision: Accept, },
    ],
    forward=[
      { matches: [Ingress("eth0"), Tcp(80)], decision: Reject, },
      {
        matches: [
          Ingress("eth0"),
          Egress("eth1"),
          Source({ address: "10.42.0.1", prefix: 24, }),
        ],
        decision: Accept,
      },
    ],
    nat=[
      {
        matches: [Egress("eth1"), Source({ address: "10.42.0.1", prefix: 24, })],
        decision: Masquerade,
      },
    ],
  )
  let bridge : @netlink.Policy = Station
  assert_false(router.installed())
  router.install()
  bridge.install()
  assert_true(router.installed())
  // The chain names, defaults, hooks and rule counts are unchanged.
  guard router is Router(input~, forward~, nat~) else { fail("missing router") }
  let changed : @netlink.Policy = Router(
    input~,
    forward=[forward[1], forward[0]],
    nat~,
  )
  assert_false(changed.installed())
  changed.install()
  assert_false(router.installed())
  router.install()
  // NAT is invalid in the input filter chain. The kernel has already
  // received the destroy and create operations when it rejects this rule.
  let invalid : @netlink.Policy = Router(
    input=[{ matches: [Ingress("eth0")], decision: Masquerade, }],
    forward=[],
    nat=[],
  )
  let rejected = try {
    invalid.install()
    false
  } catch {
    _ => true
  }
  assert_true(rejected)
  assert_true(router.installed())
  assert_true(bridge.installed())
}
