///|
test "assemble options then file then sname before interpreting their lengths" {
  let packet = wire_packet(
    b"\x35\x01\x03\x34\x01\x03\x00\x32\x01\xc0\x3d\x02\xff\x00" +
    b"\xe0\x02\x07\x08\x3d\x01\x00\x37\x01\x01\xff",
    file=b"\x32\x02\x00\x02\x3d\x03\x00\x01\x00\x37\x01\x03\xff",
    sname=b"\x3d\x09\x03\x00\x01\x02\x11\x22\x33\x44\x55\x32\x01\x64\xff",
  )
  let request = @dhcp.parse(packet[:]).unwrap()
  assert_eq(request.kind, Request)
  assert_eq(request.requested, Some(0xc0000264U))
  assert_eq(request.server_id, None) // INIT-REBOOT
  assert_eq(request.parameters, Some(b"\x01\x03"))
  let id = b"\xff\x00\x00\x00\x01\x00\x03\x00\x01\x02\x11\x22\x33\x44\x55"
  assert_eq(request.client_id, Some(id))
  let ack = @dhcp.encode(wire_network, request, { ..wire_offer, kind: Ack, })
  assert_true(ack.payload[249:].has_prefix((b"\x3d\x0f" + id)[:]))
}

///|
test "a split identifier must fit the client and link before allocating a lease" {
  let first = b"\x3d\xff" + Bytes::make(255, 1)
  let prefix = b"\x35\x01\x01" + first
  let last = b"\x3d\x03abc"
  let packet = wire_packet(prefix + last + b"\xff")
  let request = @dhcp.parse(packet[:]).unwrap()
  let out = @dhcp.encode(wire_network, request, wire_offer)
  assert_eq(out.payload.length(), 548)
  assert_true(out.payload[249:].has_prefix((first + last)[:]))
  let longer = prefix + b"\x3d\x04abcd"
  assert_eq(@dhcp.parse(wire_packet(longer + b"\xff")[:]), None)
  let advertised = wire_packet(longer + b"\x39\x02\x02\x41\xff")
  let large = @dhcp.parse(advertised[:]).unwrap()
  assert_eq(@dhcp.encode(wire_network, large, wire_offer).payload.length(), 549)
  let oversized = wire_packet(
    prefix + first + first + first + first + b"\x39\x02\xff\xff\xff",
  )
  assert_true(oversized.length() > 1472)
  assert_eq(@dhcp.parse(oversized[:]), None)
  let id = first + first + first + first + b"\x3d\x9d" + Bytes::make(157, 2)
  let no_echo = wire_packet(b"\x35\x01\x01" + id + b"\x39\x02\xff\xff\xff")
  assert_true(no_echo.length() < 1472)
  assert_eq(@dhcp.parse(no_echo[:]), None)
}

///|
test "a long identifier needs no ACK space on RELEASE or DECLINE" {
  let id = b"\x3d\xff" + Bytes::make(255, 1) + b"\x3d\x04abcd"
  let large = id + b"\x39\x02\x05\xdc\xff"
  let server = b"\x36\x04\xc0\x00\x02\x01"
  let address = b"\x32\x04\xc0\x00\x02\x64"
  let discover = @dhcp.parse(wire_packet(b"\x35\x01\x01" + large)).unwrap()
  let select = @dhcp.parse(
    wire_packet(b"\x35\x01\x03" + server + address + large),
  ).unwrap()
  let release = @dhcp.parse(
    wire_packet(
      b"\x35\x01\x07" + server + id + b"\xff",
      ciaddr=b"\xc0\x00\x02\x64",
    ),
  ).unwrap()
  let decline = @dhcp.parse(
    wire_packet(b"\x35\x01\x04" + server + address + id + b"\xff"),
  ).unwrap()
  let service = engine(capacity=1)
  for message in [release, decline] {
    assert_eq(message.client_id, discover.client_id)
    assert_eq(service.receive(0UL, discover), Some(wire_offer))
    assert_eq(service.receive(0UL, select).unwrap().kind, Ack)
    assert_eq(service.receive(0UL, message), None)
    assert_eq(service.snapshot().unwrap().counts.bound, 0)
  }
  assert_eq(service.snapshot().unwrap().counts.declined, 1)
  assert_eq(
    @dhcp.parse(
      wire_packet(b"\x35\x01\x04" + server + address + b"\x3d\x01a\xff"),
    ),
    None,
  )
}

///|
test "DECLINE and RELEASE distinguish the offered address from ciaddr" {
  let decline = wire_packet(
    b"\x35\x01\x04\x36\x04\xc0\x00\x02\x01\x32\x04\xc0\x00\x02\x64\xff",
  )
  let conflict = @dhcp.parse(decline[:]).unwrap()
  assert_eq(conflict.kind, Decline)
  assert_eq(conflict.requested, Some(0xc0000264U))
  let release = wire_packet(
    b"\x35\x01\x07\x36\x04\xc0\x00\x02\x01\xff",
    ciaddr=b"\xc0\x00\x02\x64",
  )
  let released = @dhcp.parse(release[:]).unwrap()
  assert_eq(released.kind, Release)
  assert_eq(released.ciaddr, 0xc0000264U)
  assert_eq(released.requested, None)
}

///|
test "reject incomplete packets, relay traffic and invalid option boundaries" {
  let data = wire_packet(b"\x35\x01\x01\x3d\x02\x00a\xff")
  for i in 0..<data.length() {
    assert_eq(@dhcp.parse(data[:i]), None)
  }
  for index in [0, 1, 2, 3, 16, 20, 24, 28, 236] {
    let changed = data.to_fixedarray()
    changed[index] = 0xff
    assert_eq(@dhcp.parse(Bytes::from_array(changed[:])[:]), None)
  }
  for
    malformed in [
      b"\x35\x01\x01\xff", // duplicate message type
       b"\x32\x03\x01\x02\x03\xff", b"\x33\x05\x00\x00\x00\x00\x00\xff", b"\x34\x01\x00\xff",
      b"\x34\x01\x01\xff", // file lacks an end marker
       b"\x34\x01\x02\xff", // sname lacks an end marker
       b"\x36\x01\x00\xff", b"\x37\x00\xff", b"\x39\x01\x02\xff", b"\x39\x02\x02\x3f\xff",
      b"\x3d\x01\x01\xff", b"\xe0\x04\x00\xff",
    ] {
    assert_eq(@dhcp.parse(wire_packet(b"\x35\x01\x01" + malformed)[:]), None)
  }
  for file in [b"\x34\x01\x01\xff", b"\xff\x01"] {
    let packet = wire_packet(b"\x35\x01\x01\x34\x01\x01\xff", file~)
    assert_eq(@dhcp.parse(packet[:]), None)
  }
}

///|
test "reject conflicting request phases and server messages" {
  for
    invalid in [
      b"\x35\x01\x02\xff", // OFFER
       b"\x35\x01\x03\xff", // REQUEST lacks both addresses
       b"\x35\x01\x04\x32\x04\xc0\x00\x02\x64\xff", // DECLINE lacks a server
       b"\x35\x01\x07\x36\x04\xc0\x00\x02\x01\xff", // RELEASE lacks ciaddr
       b"\x35\x01\x08\xff", // INFORM lacks ciaddr
       b"\x35\x01\x01\x36\x04\xc0\x00\x02\x01\xff", // DISCOVER names a server
    ] {
    assert_eq(@dhcp.parse(wire_packet(invalid)[:]), None)
  }
  for
    forbidden in [
      b"\x35\x01\x03\x32\x04\xc0\x00\x02\x64\xff", b"\x35\x01\x03\x36\x04\xc0\x00\x02\x01\xff",
      b"\x35\x01\x08\x33\x04\x00\x00\x00\x10\xff",
    ] {
    let packet = wire_packet(forbidden, ciaddr=b"\xc0\x00\x02\x64")
    assert_eq(@dhcp.parse(packet[:]), None)
  }
}
