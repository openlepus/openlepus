///|
/// Inspect the wire operands independently of the encoder used by installed().
fn operands(rule : PacketRule) -> Array[(Bytes, Array[@wire.Attribute])] raise {
  @wire.decode_attributes(rule.expressions()).map(entry => {
    let parts = @wire.decode_attributes(entry.payload)
    (field(parts, 1), @wire.decode_attributes(field(parts, 2)))
  })
}

///|
fn nested_value(fields : Array[@wire.Attribute], key : Int32) -> Bytes raise {
  field(@wire.decode_attributes(field(fields, key)), 1)
}

///|
test "forwarding masks the source subnet before comparing the target and TCP port" {
  let ops = operands({
    matches: [
      Source({ address: "192.0.2.169", prefix: 26, }),
      Destination("198.51.100.1"),
      Tcp(443),
    ],
    decision: Accept,
  })
  assert_eq(ops.map(op => op.0), [
    b"payload\x00", b"bitwise\x00", b"cmp\x00", b"payload\x00", b"cmp\x00", b"meta\x00",
    b"cmp\x00", b"payload\x00", b"cmp\x00", b"immediate\x00",
  ])
  assert_eq(field(ops[0].1, 3), b"\x00\x00\x00\x0c")
  assert_eq(nested_value(ops[1].1, 4), b"\xff\xff\xff\xc0")
  assert_eq(nested_value(ops[2].1, 3), b"\xc0\x00\x02\x80")
  assert_eq(field(ops[3].1, 3), b"\x00\x00\x00\x10")
  assert_eq(nested_value(ops[4].1, 3), b"\xc6\x33\x64\x01")
  assert_eq(nested_value(ops[6].1, 3), b"\x06")
  assert_eq(nested_value(ops[8].1, 3), b"\x01\xbb")
  let verdict = @wire.decode_attributes(field(ops[9].1, 2))
  assert_eq(nested_value(verdict, 2), b"\x00\x00\x00\x01")
}

///|
test "DHCP source and destination matches use opposite UDP port offsets" {
  let ops = operands({
    matches: [Ingress("lan0"), UdpSource(68), Udp(67)],
    decision: Reject,
  })
  assert_eq(nested_value(ops[1].1, 3), b"lan0\x00")
  assert_eq(nested_value(ops[3].1, 3), b"\x11")
  assert_eq(field(ops[4].1, 3), b"\x00\x00\x00\x00")
  assert_eq(nested_value(ops[5].1, 3), b"\x00\x44")
  assert_eq(field(ops[8].1, 3), b"\x00\x00\x00\x02")
  assert_eq(nested_value(ops[9].1, 3), b"\x00\x43")
  assert_eq(ops[10].0, b"reject\x00")
}

///|
test "refuse truncated names, invalid destinations and wrapping ports" {
  let invalid : Array[PacketMatch] = [
    Ingress(""),
    Egress("0123456789abcdef"),
    Ingress("lan\u0000x"),
    Destination("300.0.0.1"),
    Tcp(0),
    Udp(65536),
    UdpSource(-1),
  ]
  for item in invalid {
    let rule : PacketRule = { matches: [item], decision: Drop, }
    let encoded = Some(rule.expressions()) catch { _ => None }
    assert_true(encoded is None)
  }
  let ops = operands({
    matches: [Egress("0123456789abcde"), Udp(65535)],
    decision: Masquerade,
  })
  assert_eq(nested_value(ops[5].1, 3), b"\xff\xff")
  assert_eq(ops[6].0, b"masq\x00")
}

///|
test "router and station keep distinct families, hooks and default verdicts" {
  let router : Policy = Router(input=[], forward=[], nat=[])
  assert_eq(router.identity(), (2, "router"))
  assert_eq(Station.identity(), (7, "station"))
  guard router.chains() is [input, forward, nat] else { fail("router chains") }
  assert_eq([input.hook, forward.hook, nat.hook], [1, 2, 4])
  assert_eq([input.accept, forward.accept, nat.accept], [false, false, true])
  let fields = nat.attributes("router")
  assert_eq(field(fields, 7), b"nat\x00")
  assert_eq(
    field(@wire.decode_attributes(field(fields, 4)), 2),
    b"\x00\x00\x00\x64",
  )
  guard Station.chains() is [chain] else { fail("station chain") }
  assert_true(chain.accept)
  assert_true(
    chain.rules
    is [{ matches: [Ingress("wlan0"), IPv4, Tcp(443)], decision: Drop, }],
  )
}

///|
test "policy observation rejects a foreign family and missing or duplicate table names" {
  let request = table_request("router", 1U)
  let fields = fields_of(request, 2)
  assert_eq(field(fields, 1), b"router\x00")
  let foreign = Some(fields_of(request, 7)) catch { _ => None }
  assert_true(foreign is None)
  for row in [[], fields + fields] {
    let name = Some(field(row, 1)) catch { _ => None }
    assert_true(name is None)
  }
}

///|
test "retaining a LAN requires one matching prefix on the observed interface" {
  let lan : @model.IPv4Interface = { address: "192.0.2.7", prefix: 24, }
  guard @route.decode(@scenarios.route())
    is @route.RouteChanged(item, deleted=false) else {
    fail("route")
  }
  let prefix = @route.RouteChanged(
    {
      ..item,
      family: 2,
      table: 254U,
      output_interface: Some(7U),
      destination: Some("192.0.2.0"),
      destination_prefix: 24,
    },
    deleted=false,
  )
  assert_true(connected_prefix([prefix], 7, lan))
  assert_false(connected_prefix([prefix], 8, lan))
  assert_false(connected_prefix([prefix, prefix], 7, lan))
  assert_false(connected_prefix([prefix], 7, { ..lan, prefix: 25, }))
}
