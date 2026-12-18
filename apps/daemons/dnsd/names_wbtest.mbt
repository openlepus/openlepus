///|
fn peer_name(name : String, id : Int32, expires : String) -> @model.Lease {
  { name, mac: "02:00:00:00:00:\{id - 90}", address: "10.42.0.\{id}", expires, }
}

///|
fn LeaseNames::lookup(self : LeaseNames, label : Bytes) -> Byte? {
  let packet = b"\x40\x21\x01\x00\x00\x01\x00\x00\x00\x00\x00\x00" +
    label +
    b"\x03lan\x04test\x00\x00\x01\x00\x01"
  guard @dns.parse(packet) is Ask(query) else { abort("invalid test query") }
  let leased = self.index
  let reply = query.answer_local([], tcp=false, leased?).unwrap()
  if reply[3] == 3 {
    None
  } else {
    Some(reply[reply.length() - 1])
  }
}

///|
test "reconcile renewal, rename, release and reuse without retaining positive or negative data" {
  let names = LeaseNames::new()
  let settings = @model.Settings::initial()
  let desk = b"\x04desk"
  let box = b"\x03box"
  assert_eq(names.lookup(desk), None)
  let first = peer_name("Desk", 100, "102")
  names.replace(settings, [first], 100UL, 10UL, 16UL)
  assert_eq(names.lookup(desk), Some(100))
  let before = names.version
  names.replace(settings, [{ ..first, expires: "110", }], 101UL, 11UL, 17UL)
  names.advance(12UL)
  assert_true(names.version > before)
  assert_eq(names.lookup(desk), Some(100))
  let renamed = peer_name("Box.LAN.TEST.", 100, "112")
  names.replace(settings, [renamed], 102UL, 12UL, 18UL)
  assert_eq(names.lookup(desk), None)
  assert_eq(names.lookup(box), Some(100))
  names.replace(settings, [], 103UL, 13UL, 19UL)
  assert_eq(names.lookup(box), None)
  names.replace(settings, [peer_name("desk", 101, "110")], 104UL, 14UL, 20UL)
  assert_eq(names.lookup(desk), Some(101))
  let serving = names.version
  names.clear()
  assert_true(names.version > serving)
  assert_eq(names.lookup(desk), None)
}

///|
test "lease expiry breaks a collision and stale observations cannot be revived by a reversed clock" {
  let names = LeaseNames::new()
  let desk = b"\x04desk"
  let leases = [
    peer_name("desk", 100, "102"),
    peer_name("DESK.lan.test", 101, "112"),
  ]
  let settings = @model.Settings::initial()
  names.replace(settings, leases, 100UL, 10UL, 16UL)
  assert_eq(names.lookup(desk), None)
  let before = names.version
  names.advance(11UL)
  assert_eq(names.version, before)
  names.advance(12UL)
  assert_true(names.version > before)
  assert_eq(names.lookup(desk), Some(101))
  names.advance(16UL)
  assert_eq(names.lookup(desk), None)
  names.advance(12UL)
  assert_eq(names.lookup(desk), None)
  names.replace(settings, [leases[0]], 100UL, 10UL, 16UL)
  names.advance(12UL)
  assert_eq(names.lookup(desk), None)
  names.replace(settings, [leases[1]], 100UL, 10UL, 16UL)
  names.advance(9UL)
  assert_eq(names.lookup(desk), None)
}

///|
test "a table readable by management need not authorize any DNS answer" {
  let names = LeaseNames::new()
  let desk = b"\x04desk"
  let settings = @model.Settings::initial()
  let row = peer_name("desk", 100, "103")
  for
    invalid in [
      { ..row, expires: "*", },
      { ..row, expires: "100", },
      { ..row, expires: "0", },
      { ..row, address: "10.42.0.1", },
      { ..row, address: "10.42.0.99", },
      { ..row, address: "10.42.0.151", },
      { ..row, address: "10.43.0.100", },
      { ..row, address: "10.42.0.0100", },
      { ..row, mac: "00:00:00:00:00:00", },
      { ..row, mac: "01:00:00:00:00:00", },
      { ..row, name: "desk.example", },
    ] {
    names.replace(settings, [invalid], 100UL, 10UL, 16UL)
    assert_eq(names.lookup(desk), None)
  }
  let other = { ..row, mac: "02:00:00:00:00:ef", name: "other", }
  names.replace(settings, [row, other], 100UL, 10UL, 16UL)
  assert_eq(names.lookup(desk), None)
  let reserved = {
    ..settings,
    reservations: [{ mac: other.mac, address: row.address, }],
  }
  names.replace(reserved, [row], 100UL, 10UL, 16UL)
  assert_eq(names.lookup(desk), None)
  names.replace(reserved, [other], 100UL, 10UL, 16UL)
  assert_eq(names.lookup(b"\x05other"), Some(100))
}
