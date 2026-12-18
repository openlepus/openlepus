///|
test "the LAN datagram preserves DHCP bytes and checksums the IPv4 header" {
  let server = 0x0a2a0001U
  let reply : @dhcp.Datagram = {
    mac: b"\x02\x00\x00\x00\x00\xab",
    address: 0x0a2a0064U,
    port: 68,
    payload: Bytes::makei(300, i => i.to_byte()),
  }
  let unicast = reply.ipv4_reply(server).unwrap()
  assert_eq(unicast.length(), 328)
  assert_eq(
    @hex.encode(unicast[:28]),
    "4500014800004000401124ed0a2a00010a2a00640043004401340000",
  )
  assert_eq(unicast[28:], reply.payload[:])
  let broadcast = @dhcp.Datagram::ipv4_reply(
    {
      ..reply,
      mac: b"\xff\xff\xff\xff\xff\xff",
      address: 0xffffffffU,
      payload: Bytes::make(1472, 0x55),
    },
    server,
  ).unwrap()
  assert_eq(broadcast.length(), 1500)
  assert_eq(
    @hex.encode(broadcast[:28]),
    "450005dc0000400040112ae70a2a0001ffffffff0043004405c80000",
  )
  assert_true(
    @dhcp.Datagram::ipv4_reply(
      { ..reply, payload: Bytes::make(240, 0), },
      server,
    )
    is Some(_),
  )
  for
    invalid in [
      { ..reply, mac: b"", },
      { ..reply, port: 67, },
      { ..reply, payload: Bytes::make(239, 0), },
      { ..reply, payload: Bytes::make(1473, 0), },
    ] {
    assert_true(invalid.ipv4_reply(server) is None)
  }
}

///|
test "an isolated recovery frame must pass both checksums before allocation" {
  let store = @dhcp.Store::new(Rescue, 4, guard_second=true).unwrap()
  let pool : @dhcp.Pool = {
    network: { ..wire_network, dns: 0U, router: 0U, },
    first: 0xc0000264U,
    last: 0xc0000267U,
    lease_seconds: 60U,
  }
  let engine = @dhcp.Engine::start(store, pool, 0UL).unwrap()
  let server = b"\x52\x54\x00\x00\x03\x01"
  // Independent IPv4 and UDP checksums. The final option byte is odd.
  let header = @hex.decode(
    "ffffffffffff02112233445508004500011100004000401139dd00000000ffffffff0044004300fd7f14",
  )
  let frame = header + wire_packet(b"\x00\x35\x01\x01\xff")
  // Foreign Ethernet destination, wrong source, bad IP checksum,
  // fragmentation, port, UDP length, checksum and payload damage.
  for offset in [0, 7, 12, 14, 20, 24, 35, 37, 39, 40, 46] {
    let bad = frame.to_fixedarray()
    bad[offset] = bad[offset] ^ 1
    assert_eq(engine.ethernet(1UL, server, Bytes::from_array(bad[:])[:]), None)
  }
  for i in 0..<frame.length() {
    assert_eq(engine.ethernet(1UL, server, frame[:i]), None)
  }
  assert_eq(engine.snapshot().unwrap().counts.available, 4)
  let reply = engine.ethernet(2UL, server, frame[:]).unwrap()
  assert_eq(reply[:6], frame[6:12])
  assert_eq(reply[6:12], server[:])
  assert_eq(reply[34:38], b"\x00\x43\x00\x44"[:])
  let request = @dhcp.parse(frame[42:]).unwrap()
  let expected = @dhcp.encode(pool.network, request, {
    ..wire_offer,
    lease_seconds: Some(60U),
  })
  assert_eq(reply[42:], expected.payload[:])
  assert_eq(engine.snapshot().unwrap().counts.offered, 1)
  // A zero UDP checksum is allowed on IPv4. Ignore Ethernet padding.
  let padded = header[:40].to_owned() +
    b"\x00\x00" +
    frame[42:].to_owned() +
    b"\xff"
  assert_eq(engine.ethernet(2UL, server, padded[:]), Some(reply))
  engine.stop()
  assert_eq(engine.ethernet(3UL, server, frame[:]), None)
}

///|
test "Rescue checks before emitting a frame and uses the original request for the alternative" {
  let store = @dhcp.Store::new(Rescue, 4, guard_second=true).unwrap()
  let network = { ..wire_network, dns: 0U, router: 0U, }
  let server = @dhcp.Engine::start(store, { ..pool, network, }, 0UL).unwrap()
  let header = @hex.decode(
    "ffffffffffff02112233445508004500011100004000401139dd00000000ffffffff0044004300fd7f14",
  )
  let input = header + wire_packet(b"\x00\x35\x01\x01\xff")
  assert_true(server.begin_ethernet(1UL, device, input[:100]) is Done(None))
  let first = checking(server.begin_ethernet(1UL, device, input[:]))
  let next = checking(first.finish(1UL, Occupied))
  guard next.finish(1UL, Silent) is Done(Some(reply)) else {
    fail("missing offer")
  }
  let frame = reply.ethernet(1UL, device).unwrap()
  let packet = reply.encode(1UL).unwrap()
  assert_eq(frame[:6], packet.mac[:])
  assert_eq(frame[14:], packet.ipv4[:])
  assert_true(packet.current(1UL))
  let request = @dhcp.parse(input[42:]).unwrap()
  let expected = @dhcp.encode(network, request, {
    ..wire_offer,
    yiaddr: pool.first + 1U,
  })
  assert_eq(frame[:6], request.chaddr[:])
  assert_eq(frame[42:], expected.payload[:])
  server.stop()
  assert_false(packet.current(1UL))
  assert_true(reply.encode(1UL) is None)
  assert_eq(reply.ethernet(1UL, device), None)
}
