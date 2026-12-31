///|
test "address cleanup selects only the requested interface" {
  let address = @route.decode(@scenarios.address())
  assert_eq(address_cleanup([address], 7), [
    @core_netlink.DeleteAddress(7, b"\xc0\x00\x02\x07", 24),
  ])
  assert_eq(address_cleanup([address], 8), [])
  assert_true(
    try {
      address_cleanup([address, address], 7) |> ignore
      false
    } catch {
      _ => true
    },
  )
  if address is @route.AddressChanged(item, deleted=false) {
    for
      unsupported in [
        { ..item, family: 10, },
        { ..item, address: Some("192.0.2.8"), },
        { ..item, local_address: None, },
      ] {
      assert_true(
        try {
          address_cleanup(
            [@route.AddressChanged(unsupported, deleted=false)],
            7,
          )
          |> ignore
          false
        } catch {
          _ => true
        },
      )
    }
  } else {
    fail("expected address")
  }
}

///|
test "WAN route cleanup rejects unfamiliar routes before any write" {
  let gateway = b"\xc0\x00\x02\x01"
  let default = @route.decode(
    @core_netlink.ReplaceDefaultRoute(7, gateway).request(1U),
  )
  assert_eq(route_cleanup([default], 7), [
    @core_netlink.DeleteDefaultRoute(7, gateway),
  ])
  assert_eq(route_cleanup([default], 8), [])
  assert_true(gateway_matches([default], 7, gateway))
  assert_false(gateway_matches([], 7, gateway))
  assert_false(gateway_matches([default], 7, b"\xc0\x00\x02\xfe"))
  let other_default = @route.decode(
    @core_netlink.ReplaceDefaultRoute(8, gateway).request(2U),
  )
  assert_true(
    try {
      ignore(gateway_matches([other_default], 7, gateway))
      false
    } catch {
      _ => true
    },
  )
  assert_true(
    try {
      route_cleanup([default, default], 7) |> ignore
      false
    } catch {
      _ => true
    },
  )
  let foreign = @route.decode(@scenarios.route())
  assert_true(
    try {
      route_cleanup([foreign], 7) |> ignore
      false
    } catch {
      _ => true
    },
  )
  if foreign is @route.RouteChanged(item, deleted=false) {
    let connected = @route.RouteChanged(
      { ..item, protocol: 2, scope: 253, },
      deleted=false,
    )
    assert_eq(route_cleanup([connected], 7), [])
    let disconnected = @route.RouteChanged(
      { ..item, protocol: 2, scope: 253, flags: 16U, },
      deleted=false,
    )
    assert_eq(route_cleanup([disconnected], 7), [])
    let dead = @route.RouteChanged(
      { ..item, protocol: 2, scope: 253, flags: 17U, },
      deleted=false,
    )
    assert_true(
      try {
        route_cleanup([dead], 7) |> ignore
        false
      } catch {
        _ => true
      },
    )
    assert_true(wan_route_present([connected], 7))
    assert_false(wan_route_present([connected], 8))
    let abnormal = @route.RouteChanged(
      { ..item, protocol: 2, scope: 253, route_type: 6, },
      deleted=false,
    )
    assert_true(
      try {
        route_cleanup([abnormal], 7) |> ignore
        false
      } catch {
        _ => true
      },
    )
    let multipath = @route.RouteChanged(
      {
        ..item,
        output_interface: None,
        attributes: [
          { raw_kind: 9, payload: b"\x08\x00\x00\x00\x07\x00\x00\x00", },
        ],
      },
      deleted=false,
    )
    assert_true(
      try {
        route_cleanup([multipath], 7) |> ignore
        false
      } catch {
        _ => true
      },
    )
    assert_eq(route_cleanup([multipath], 8), [])
    let indirect = @route.RouteChanged(
      {
        ..item,
        output_interface: None,
        attributes: [{ raw_kind: 30, payload: b"\x01\x00\x00\x00", }],
      },
      deleted=false,
    )
    assert_true(
      try {
        route_cleanup([indirect], 7) |> ignore
        false
      } catch {
        _ => true
      },
    )
    let metric = @route.RouteChanged(
      {
        ..item,
        destination_prefix: 0,
        gateway: Some("192.0.2.1"),
        protocol: 3,
        scope: 0,
        priority: Some(100U),
      },
      deleted=false,
    )
    assert_true(
      try {
        route_cleanup([metric], 7) |> ignore
        false
      } catch {
        _ => true
      },
    )
  } else {
    fail("expected route")
  }
  if default is @route.RouteChanged(item, deleted=false) {
    let disconnected = @route.RouteChanged(
      { ..item, flags: 16U, },
      deleted=false,
    )
    assert_eq(route_cleanup([disconnected], 7), [
      @core_netlink.DeleteDefaultRoute(7, gateway),
    ])
    assert_true(gateway_matches([disconnected], 7, gateway))
  } else {
    fail("expected default route")
  }
}

///|
async test "an uncertain removal succeeds only after observing absence" {
  let change = @core_netlink.DeleteAddress(7, b"\xc0\x00\x02\x07", 24)
  let mut reads = 0
  remove_with(change, 1U, (_, _) => fail("lost acknowledgement"), () => {
    reads += 1
    []
  })
  assert_eq(reads, 1)
  assert_true(
    try {
      remove_with(change, 1U, (_, _) => fail("lost acknowledgement"), () => {
        [change]
      })
      false
    } catch {
      _ => true
    },
  )
  reads = 0
  assert_true(
    try {
      @async.with_timeout(20, () => {
        remove_with(change, 1U, (_, _) => @async.sleep(1000), () => {
          reads += 1
          []
        })
      })
      false
    } catch {
      _ => true
    },
  )
  assert_eq(reads, 0)
}
