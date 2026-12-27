///|
fn fixture_link(
  name : String,
  index : Int32,
  owner? : Int32,
  up~ : Bool = false,
  kind? : String,
  mac~ : Bytes = b"\x02abcde",
) -> @route.Event raise {
  let attrs : Array[@wire.Attribute] = [{ raw_kind: 1, payload: mac, }]
  if owner is Some(id) {
    attrs.push({
      raw_kind: 10,
      payload: @wire.uint_payload(id.reinterpret_as_uint()),
    })
  }
  if kind is Some(value) {
    attrs.push({
      raw_kind: 18,
      payload: @wire.encode_attributes([
        { raw_kind: 1, payload: @wire.string_payload(value), },
        {
          raw_kind: 2,
          payload: @wire.encode_attributes([{ raw_kind: 7, payload: b"\x01", }]),
        },
      ]),
    })
  }
  @route.LinkChanged(
    {
      index,
      family: 0,
      hardware_type: 1,
      flags: if up {
        1U
      } else {
        0U
      },
      name: Some(name),
      mtu: None,
      operstate: None,
      address: None,
      attributes: attrs,
    },
    deleted=false,
  )
}

///|
test "R3 restart resumes only missing members and never cycles active links" {
  let ports = [
    fixture_link("wan", 3),
    fixture_link("lan0", 4),
    fixture_link("lan1", 5),
    fixture_link("lan2", 6),
    fixture_link("lan3", 7),
  ]
  assert_eq(r3_plan(ports), [CreateBridge("br-lan", b"\x02abcde")])
  let bridge = fixture_link("br-lan", 11, kind="bridge")
  let other = [fixture_link("lan4", 8)]
  assert_eq(r3_plan([bridge, ..ports, ..other]), [
    JoinBridge(4, 11),
    LinkUp(4),
    JoinBridge(5, 11),
    LinkUp(5),
    JoinBridge(6, 11),
    LinkUp(6),
    JoinBridge(7, 11),
    LinkUp(7),
  ])
  let active = [
    ports[0],
    bridge,
    ..other,
    fixture_link("lan0", 4, owner=11, up=true),
    fixture_link("lan1", 5, owner=11, up=true),
  ]
  assert_eq(r3_plan([..active, fixture_link("lan2", 6, owner=11), ports[4]]), [
    LinkUp(6),
    JoinBridge(7, 11),
    LinkUp(7),
  ])
  assert_eq(
    r3_plan(
      [
        ..active,
        fixture_link("lan2", 6, owner=11, up=true),
        fixture_link("lan3", 7, owner=11, up=true),
      ],
    ),
    [],
  )
}

///|
test "R3 refuses incomplete or conflicting switch ownership" {
  let ports = [
    fixture_link("wan", 3),
    fixture_link("lan0", 4),
    fixture_link("lan1", 5),
    fixture_link("lan2", 6),
  ]
  let all = [..ports, fixture_link("lan3", 7)]
  let bridge = fixture_link("br-lan", 11, kind="bridge")
  for
    inventory in [
      ports,
      [..all, all[0]],
      [..all, fixture_link("foreign", 3)],
      [..all[1:]],
      [fixture_link("wan", 3, owner=22), ..all[1:]],
      [..all, fixture_link("br-lan", 11, kind="dummy")],
      [..all, fixture_link("br-lan", 11, kind="bridge", mac=b"\x02other")],
      [fixture_link("wan", 3, owner=11), ..all[1:], bridge],
      [..all, bridge, fixture_link("lan4", 8, owner=11)],
      [..ports, bridge, fixture_link("lan3", 7, owner=22)],
    ] {
    assert_true((Some(r3_plan(inventory)) catch { _ => None }) is None)
  }
}

///|
test "a bridge without switch VLAN filtering cannot be adopted" {
  let kind : @wire.Attribute = { raw_kind: 1, payload: b"bridge\x00", }
  assert_false(verified_bridge(@wire.encode_attributes([kind])))
  assert_false(
    verified_bridge(
      @wire.encode_attributes([
        kind,
        {
          raw_kind: 2,
          payload: @wire.encode_attributes([{ raw_kind: 7, payload: b"\x00", }]),
        },
      ]),
    ),
  )
}

///|
fn r3_plan(events : Array[@route.Event]) -> Array[@core_netlink.Mutation] raise {
  bridge_plan(events, @ports.r3_layout())
}
