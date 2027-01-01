///|
/// Synthetic DHCP packets with independent, literal wire expectations.
fn wire_packet(
  options : Bytes,
  broadcast~ : Bool = false,
  ciaddr~ : Bytes = b"\x00\x00\x00\x00",
  file~ : Bytes = b"",
  sname~ : Bytes = b"",
) -> Bytes {
  b"\x01\x01\x06\x00\x89\xab\xcd\xef\x00\x07" +
  (if broadcast { b"\x80\x00" } else { b"\x00\x00" }) +
  ciaddr +
  Bytes::make(12, 0) +
  b"\x02\x11\x22\x33\x44\x55" +
  Bytes::make(10, 0) +
  sname +
  Bytes::make(64 - sname.length(), 0) +
  file +
  Bytes::make(128 - file.length(), 0) +
  b"\x63\x82\x53\x63" +
  options
}

///|
let wire_network : @dhcp.Network = {
  server_id: 0xc0000201U,
  mask: 0xffffff00U,
  router: 0xc0000201U,
  dns: 0xc0000235U,
}

///|
let wire_offer : @dhcp.Reply = {
  kind: Offer,
  yiaddr: 0xc0000264U,
  lease_seconds: Some(3600U),
}

///|
test "short replay does not advertise zero or equal renewal timers" {
  let req = @dhcp.parse(wire_packet(b"\x35\x01\x01\x37\x02\x3a\x3b\xff")).unwrap()
  for seconds in [1U, 2U, 3U, 4U] {
    let out = @dhcp.encode(wire_network, req, {
      ..wire_offer,
      kind: Ack,
      lease_seconds: Some(seconds),
    })
    assert_eq(out.payload[254], seconds.to_byte())
    assert_eq(out.payload[255], if seconds < 4U { b'\xff' } else { b'\x3a' })
  }
}

///|
test "DISCOVER survives a nonzero input offset and returns a repeatable unicast OFFER" {
  let data = b"prefix" +
    wire_packet(b"\x35\x01\x01\x33\x04\x00\x00\x0e\x10\x0c\x04peer\xff") +
    b"suffix"
  let request = @dhcp.parse(data[6:data.length() - 6]).unwrap()
  assert_eq(request.kind, Discover)
  assert_eq(request.xid, 0x89abcdefU)
  assert_eq(request.hostname, Some(b"peer"))
  assert_eq(request.lease_seconds, Some(3600U))
  assert_eq(request.client_id, None)
  let out = @dhcp.encode(wire_network, request, wire_offer)
  assert_eq(out.address, wire_offer.yiaddr)
  assert_eq(out.mac, b"\x02\x11\x22\x33\x44\x55")
  assert_eq(out.port, 68)
  // BOOTREPLY clears the elapsed seconds and copies the transaction and MAC.
  let expected = b"\x02\x01\x06\x00\x89\xab\xcd\xef" +
    Bytes::make(8, 0) +
    b"\xc0\x00\x02\x64" +
    Bytes::make(8, 0) +
    out.mac +
    Bytes::make(202, 0) +
    b"\x63\x82\x53\x63\x35\x01\x02\x36\x04\xc0\x00\x02\x01" +
    b"\x33\x04\x00\x00\x0e\x10\x01\x04\xff\xff\xff\x00" +
    b"\x03\x04\xc0\x00\x02\x01\x06\x04\xc0\x00\x02\x35" +
    b"\x3a\x04\x00\x00\x07\x08\x3b\x04\x00\x00\x0c\x4e\xff" +
    Bytes::make(14, 0)
  assert_eq(out.payload, expected)
  assert_eq(@dhcp.encode(wire_network, request, wire_offer), out)
}

///|
test "echo opaque identifiers in OFFER, ACK and NAK independently of option 55" {
  for
    id in [
      b"\x01\x02\x11\x22\x33\x44\x55", b"\xff\x00\x00\x00\x01\x00\x03\x00\x01\x02\x11\x22\x33\x44\x55",
    ] {
    let opt = Bytes::from_array([61, id.length().to_byte()]) + id
    let discover = wire_packet(
      b"\x35\x01\x01" + opt + b"\x37\x01\x06\xff",
      broadcast=true,
    )
    let offer = @dhcp.encode(
      wire_network,
      @dhcp.parse(discover[:]).unwrap(),
      wire_offer,
    )
    assert_eq(offer.address, 0xffffffffU)
    assert_eq(offer.mac, b"\xff\xff\xff\xff\xff\xff")
    assert_true(offer.payload[10:12].equal_to_bytes(b"\x80\x00"))
    assert_true(offer.payload[249:].has_prefix(opt[:]))
    let selecting = wire_packet(
      b"\x35\x01\x03\x32\x04\xc0\x00\x02\x64\x36\x04\xc0\x00\x02\x01" +
      opt +
      b"\x37\x07\x06\x03\x01\x06\x3d\x33\xef\xff",
    )
    let request = @dhcp.parse(selecting[:]).unwrap()
    assert_eq(request.kind, Request)
    assert_eq(request.requested, Some(0xc0000264U))
    assert_eq(request.server_id, Some(wire_network.server_id))
    let ack = @dhcp.encode(wire_network, request, { ..wire_offer, kind: Ack, })
    let expected = b"\x35\x01\x05\x36\x04\xc0\x00\x02\x01" +
      opt +
      b"\x33\x04\x00\x00\x0e\x10\x06\x04\xc0\x00\x02\x35" +
      b"\x01\x04\xff\xff\xff\x00\x03\x04\xc0\x00\x02\x01\xff"
    assert_true(ack.payload[240:].has_prefix(expected[:]))
    assert_eq(ack.address, wire_offer.yiaddr)
    assert_eq(ack.mac, request.chaddr)
    let nak = @dhcp.encode(wire_network, request, {
      kind: Nak,
      yiaddr: 0U,
      lease_seconds: None,
    })
    assert_eq(nak.address, 0xffffffffU)
    assert_eq(nak.mac, offer.mac)
    assert_true(nak.payload[12:28].equal_to_bytes(Bytes::make(16, 0)))
    let only = b"\x35\x01\x06\x36\x04\xc0\x00\x02\x01" + opt + b"\xff"
    assert_true(nak.payload[240:].has_prefix(only[:]))
  }
}

///|
test "renewal, rebinding and INFORM use ciaddr even with the broadcast flag set" {
  for broadcast in [true, false] {
    let data = wire_packet(
      b"\x35\x01\x03\xff",
      broadcast~,
      ciaddr=b"\xc0\x00\x02\x64",
    )
    let request = @dhcp.parse(data[:]).unwrap()
    assert_eq(request.ciaddr, wire_offer.yiaddr)
    assert_eq(request.requested, None)
    assert_eq(request.server_id, None)
    let ack = @dhcp.encode(wire_network, request, { ..wire_offer, kind: Ack, })
    assert_eq(ack.address, request.ciaddr)
    assert_eq(ack.mac, request.chaddr)
    assert_true(
      ack.payload[12:20].equal_to_bytes(b"\xc0\x00\x02\x64\xc0\x00\x02\x64"),
    )
    let nak = @dhcp.encode(wire_network, request, {
      kind: Nak,
      yiaddr: 0U,
      lease_seconds: None,
    })
    assert_eq(nak.address, 0xffffffffU)
    assert_true(
      nak.payload[240:].has_prefix(
        b"\x35\x01\x06\x36\x04\xc0\x00\x02\x01\xff"[:],
      ),
    )
  }
  let data = wire_packet(
    b"\x35\x01\x08\xff",
    ciaddr=b"\xc0\x00\x02\x05",
    broadcast=true,
  )
  let inform = @dhcp.parse(data[:]).unwrap()
  assert_eq(inform.kind, Inform)
  let offline = { ..wire_network, router: 0U, dns: 0U, }
  let out = @dhcp.encode(offline, inform, {
    kind: Ack,
    yiaddr: 0U,
    lease_seconds: None,
  })
  assert_eq(out.address, 0xc0000205U)
  assert_eq(out.mac, inform.chaddr)
  assert_true(out.payload[16:20].equal_to_bytes(Bytes::make(4, 0)))
  assert_true(out.payload[249:].has_prefix(b"\x01\x04\xff\xff\xff\x00\xff"[:]))
}

///|
test "requested DNS and time options preserve resolver preference and omit duplicates" {
  let request = @dhcp.parse(
    wire_packet(b"\x35\x01\x01\x37\x04\x06\x2a\x06\x2a\xff"),
  ).unwrap()
  let reply = @dhcp.encode(
    wire_network,
    request,
    wire_offer,
    alternate=0xc0000237U,
    ntp=0xc000027bU,
  )
  assert_eq(
    reply.payload[255:272].to_owned(),
    b"\x06\x08\xc0\x00\x02\x35\xc0\x00\x02\x37\x2a\x04\xc0\x00\x02\x7b\xff",
  )
  let single = @dhcp.encode(
    wire_network,
    request,
    wire_offer,
    alternate=wire_network.dns,
  )
  assert_eq(single.payload[255:262].to_owned(), b"\x06\x04\xc0\x00\x02\x35\xff")
}
