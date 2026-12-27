///|
fn ack_for(request : @wire.Message, code : Int32) -> Bytes raise {
  let original = @wire.encode(request)
  @wire.encode({
    header: {
      kind: 2,
      flags: 0x100,
      sequence: request.header.sequence,
      port: 0U,
    },
    payload: @wire.uint_payload(code.reinterpret_as_uint()) +
    @wire.copy_range(original, 0, 16),
  })
}

///|
test "mutation requests encode only the intended link, address and route" {
  let link = LinkUp(7).request(42U)
  assert_eq(link.header.kind, 16)
  assert_eq(link.header.flags, 5)
  assert_eq(@wire.u32(link.payload, 4), 7U)
  assert_eq(@wire.u32(link.payload, 8), 1U)
  assert_eq(@wire.u32(link.payload, 12), 1U)
  let mac = SetLocalMac(7, b"\x02\x01\x02\x03\x04\x05").request(49U)
  assert_eq((mac.header.kind, mac.header.flags), (16, 5))
  assert_eq(@wire.u32(mac.payload, 4), 7U)
  assert_eq(
    mac.payload[8:].to_owned(),
    b"\x00\x00\x00\x00\x00\x00\x00\x00\x0a\x00\x01\x00\x02\x01\x02\x03\x04\x05\x00\x00",
  )
  let down = LinkDown(7).request(46U)
  assert_eq(@wire.u32(down.payload, 8), 0U)
  assert_eq(@wire.u32(down.payload, 12), 1U)
  let ip = b"\xc0\x00\x02\x01"
  let added = AddAddress(7, ip, 24).request(43U)
  let removed = DeleteAddress(7, ip, 24).request(44U)
  assert_eq((added.header.kind, added.header.flags), (20, 0x605))
  assert_eq((removed.header.kind, removed.header.flags), (21, 5))
  assert_eq(added.payload[0], b'\x02')
  assert_eq(added.payload[1], b'\x18')
  assert_eq(@wire.u32(added.payload, 4), 7U)
  let addresses = @wire.decode_attributes(
    @wire.copy_range(added.payload, 8, added.payload.length() - 8),
  )
  assert_eq(addresses.length(), 2)
  assert_eq((addresses[0].kind(), addresses[0].payload), (1, ip))
  assert_eq((addresses[1].kind(), addresses[1].payload), (2, ip))
  let route = ReplaceDefaultRoute(7, ip).request(45U)
  assert_eq((route.header.kind, route.header.flags), (24, 0x505))
  let delete = DeleteDefaultRoute(7, ip).request(46U)
  assert_eq((delete.header.kind, delete.header.flags), (25, 5))
  assert_eq(delete.payload, route.payload)
  assert_eq(route.payload[4], b'\xfe')
  let attrs = @wire.decode_attributes(
    @wire.copy_range(route.payload, 12, route.payload.length() - 12),
  )
  assert_eq((attrs[0].kind(), attrs[0].payload), (5, ip))
  assert_eq((attrs[1].kind(), @wire.u32(attrs[1].payload, 0)), (4, 7U))
}

///|
test "mutations reject invalid interface addresses before encoding" {
  for
    change in [
      LinkUp(0),
      CreateBridge("br-home", b"short"),
      CreateBridge("br-1234567890123", b"\x02abcde"),
      CreateBridge("br-\u0000", b"\x02abcde"),
      CreateBridge("br-home", Bytes::make(6, 0)),
      CreateBridge("br-home", b"\x01abcde"),
      JoinBridge(0, 3),
      JoinBridge(3, 0),
      JoinBridge(3, 3),
      SetLocalMac(1, b"short"),
      SetLocalMac(1, b"\x00abcde"),
      SetLocalMac(1, b"\x03abcde"),
      AddAddress(1, b"bad", 24),
      AddAddress(1, b"1234", 0),
      DeleteAddress(1, b"1234", 33),
      ReplaceDefaultRoute(-1, b"1234"),
    ] {
    assert_true(
      try {
        change.request(1U) |> ignore
        false
      } catch {
        _ => true
      },
    )
  }
}

///|
test "acknowledgements require the kernel and the exact echoed request" {
  let request = LinkUp(7).request(42U)
  let accepted = MutationAck::new(request)
  let other = LinkUp(7).request(43U)
  accepted.accept(ack_for(other, 0), kernel=true, truncated=false)
  assert_eq(accepted.status(), Pending)
  accepted.accept(ack_for(request, 0), kernel=true, truncated=false)
  assert_eq(accepted.status(), Applied)
  assert_true(
    try {
      accepted.accept(ack_for(request, 0), kernel=true, truncated=false)
      false
    } catch {
      _ => true
    },
  )
  let rejected = MutationAck::new(request)
  rejected.accept(ack_for(request, -13), kernel=true, truncated=false)
  assert_eq(rejected.status(), Rejected(-13))
  for
    (data, kernel, truncated) in [
      (ack_for(request, 0), false, false),
      (ack_for(request, 0), true, true),
      (b"bad", true, false),
      (ack_for(AddAddress(7, b"1234", 24).request(42U), 0), true, false),
    ] {
    let state = MutationAck::new(request)
    assert_true(
      try {
        state.accept(data, kernel~, truncated~)
        false
      } catch {
        _ => true
      },
    )
    assert_true(
      try {
        state.status() |> ignore
        false
      } catch {
        _ => true
      },
    )
  }
}

///|
test "unrelated acknowledgements cannot wait without bound" {
  let state = MutationAck::new(LinkUp(7).request(42U))
  let unrelated = ack_for(LinkUp(7).request(43U), 0)
  for _ in 0..<16 {
    state.accept(unrelated, kernel=true, truncated=false)
  }
  assert_true(
    try {
      state.accept(unrelated, kernel=true, truncated=false)
      false
    } catch {
      _ => true
    },
  )
  assert_true(
    try {
      state.status() |> ignore
      false
    } catch {
      _ => true
    },
  )
}

///|
test "create an exclusive bridge with a fixed gateway MAC and attach by index" {
  let mac = b"\x02abcde"
  let create = CreateBridge("br-home", mac).request(50U)
  assert_eq((create.header.kind, create.header.flags), (16, 0x605))
  assert_eq(create.payload[:16].to_owned(), Bytes::make(16, 0))
  let attrs = @wire.decode_attributes(create.payload[16:].to_owned())
  assert_eq((attrs[0].kind(), @wire.cstring(attrs[0].payload)), (3, "br-home"))
  assert_eq((attrs[1].kind(), attrs[1].payload), (1, mac))
  assert_eq(attrs[2].kind(), 18)
  let kind = attrs[2].children()[0]
  let data = attrs[2].children()[1]
  assert_eq(data.kind(), 2)
  assert_eq(data.children(), [{ raw_kind: 7, payload: b"\x01", }])
  assert_eq((kind.kind(), @wire.cstring(kind.payload)), (1, "bridge"))
  let join = JoinBridge(4, 9).request(51U)
  assert_eq((join.header.kind, join.header.flags), (16, 5))
  assert_eq(@wire.u32(join.payload, 4), 4U)
  assert_eq(join.payload[16:].to_owned(), b"\x08\x00\x0a\x00\x09\x00\x00\x00")
}
