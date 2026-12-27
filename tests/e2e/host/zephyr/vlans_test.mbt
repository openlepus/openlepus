///|
let servers : Array[Bytes] = [
  primary, b"\xc0\xa8\x0a\x01", b"\xc0\xa8\x14\x01", b"\x0a\x1e\x00\x01",
]

///|
let names : Array[String] = ["openlepus", "office", "sensors", "guest"]

///|
async fn Switch::vlans(self : Switch) -> Unit {
  for port in 2..<=4 {
    ignore(self.save(port, 2, (port - 1) * 10))
  }
  ignore(self.save(5, 3, 0, tags=[10, 20, 30]))
  for slot in 1..<4 {
    let flags = match slot {
      1 => 3
      2 => 11
      _ => 9
    }
    let trial = self.configure_scope(
      slot,
      servers[slot],
      names[slot],
      flags,
      slot * 10,
      100,
      199,
      slot * 300,
    )
    ignore(self.post(trial, 0, 1))
  }
  self.boot()
  self.check_scopes()
  self.fill_scopes()
  let full = self.state()
  let moved = change(full, 1)
  moved.blit_from_bytesview(24, b"\xc0\xa8\x58")
  let pending = self.state(body=Bytes::from_array(moved))
  assert_eq(read32(pending, 988 + 1224), 0)
  let restored = self.post(pending, 0, 2)
  assert_eq(restored[988 + 1224 + 99 * 12 + 3], 199)
}

///|
async fn Switch::check_scopes(self : Switch) -> Unit {
  let snapshot = self.state()
  let duplicate = change(snapshot, 2)
  duplicate.blit_from_bytesview(12, @lab.word(10))
  ignore(self.state(body=Bytes::from_array(duplicate), status=400))
  duplicate.blit_from_bytesview(12, @lab.word(20))
  duplicate.blit_from_bytesview(24, servers[1][:3])
  ignore(self.state(body=Bytes::from_array(duplicate), status=400))
  let assigned = []
  for slot, server in servers {
    let trunk = slot == 2
    let offer = self.link(slot, dhcp_packet(42, 1, 17, server~), trunk~)
    guard offer is [data] && data.length() > 284 && data[284] == 2 else {
      fail("missing offer")
    }
    let requested = data[61].to_int()
    let grant = self.link(
      slot,
      dhcp_packet(42, 3, 17, requested~, server~),
      trunk~,
    )
    guard grant is [ack] && ack.length() > 284 && ack[284] == 5 else {
      fail("missing ack")
    }
    assert_eq(ack[58:62].to_owned(), ip(server, requested))
    assert_true(ack.find(b"\x36\x04" + server) is Some(_))
    assert_eq(ack.find(b"\x06\x04" + server) is Some(_), slot != 3)
    assigned.push(requested)
  }
  let leases = self.state()
  for slot, server in servers {
    let at = 988 + 1224 * slot
    assert_eq(
      leases[at:at + 10].to_owned(),
      ip(server, assigned[slot]) + client(42),
    )
    if slot == 0 {
      continue
    }
    let trunk = slot == 1
    dns(
      (_, frame) => {
        let packets = self.link(slot, frame, trunk~)
        assert_true(packets.length() <= 1)
        packets.last().unwrap_or(b"")
      },
      server,
      42,
      assigned[slot],
      isolated=slot == 3,
      label=names[slot],
    )
    ignore(
      self.in_band(
        server,
        names[slot] + ".test",
        allowed=slot == 1,
        slot~,
        ingress=slot,
        trunk~,
      ),
    )
  }
  ignore(
    self.in_band(servers[1], "office.test", allowed=false, slot=1, ingress=2),
  )
  let edit = change(leases, 2)
  edit[5] = 2
  let trial = self.state(body=Bytes::from_array(edit))
  ignore(self.in_band(servers[2], "sensors.test", slot=2, ingress=2))
  async fn offers(slot : Int32) -> Array[Bytes] {
    self.link(slot, dhcp_packet(43, 1, 99, server=servers[slot]))
  }
  assert_eq(offers(2), [])
  assert_true(offers(1) is [a] && a.length() > 284 && a[284] == 2)
  ignore(self.post(trial, 0, 2))
  ignore(
    self.in_band(servers[2], "sensors.test", allowed=false, slot=2, ingress=2),
  )
  assert_true(offers(2) is [a] && a.length() > 284 && a[284] == 2)
}

///|
async fn Switch::fill_scopes(self : Switch) -> Unit {
  let edit = change(self.state(), 0)
  edit[8] = 199
  edit.blit_from_bytesview(10, @lab.word(900))
  ignore(self.post(self.state(body=Bytes::from_array(edit)), 0, 1))
  self.boot()
  for slot, server in servers {
    let addresses : Set[Int32] = Set([])
    for id in 1..<=100 {
      let xid = 0x10000 + id
      let offer = self.exchange(
          slot + 1,
          dhcp_packet(id, 1, xid, seconds=240, server~),
          wait=0,
        )[slot]
      guard offer is [data] && data.length() > 284 && data[284] == 2 else {
        fail("missing offer \{slot}/\{id}")
      }
      let requested = data[61].to_int()
      let grant = self.exchange(
          slot + 1,
          dhcp_packet(id, 3, xid, requested~, seconds=240, server~),
          wait=0,
        )[slot]
      guard grant is [ack] && ack.length() > 284 && ack[284] == 5 else {
        fail("missing grant \{slot}/\{id}")
      }
      assert_eq(ack[58:62].to_owned(), ip(server, requested))
      addresses.insert(requested)
    }
    assert_eq(addresses.length(), 100)
    assert_eq(self.exchange(slot + 1, dhcp_packet(101, 1, 1, server~))[slot], [])
  }
  let full = self.state()
  for slot, server in servers {
    for i in 0..<100 {
      let at = 988 + 1224 * slot + 12 * i
      assert_eq(full[at:at + 4].to_owned(), ip(server, 100 + i))
      assert_true(@lab.u16(full, at + 10) > 0)
    }
  }
}
