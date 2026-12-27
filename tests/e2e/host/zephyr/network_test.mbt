///|
async fn Switch::single(self : Switch, frame : Bytes) -> Bytes {
  let frames = self.exchange(1, frame, wait=120)[0]
  guard frames.length() <= 1 else { fail("multiple client replies") }
  frames.last().unwrap_or(b"")
}

///|
async fn Switch::auto_ip(self : Switch) -> Unit {
  @async.sleep(350)
  guard self.received[0].filter(p => p.length() > 284 && p[284] == 1)
    is [discover, ..] else {
    fail("missing management DHCP discovery")
  }
  let xid = discover[46:50].to_owned()
  async fn deliver(kind : Byte) -> Array[Bytes] {
    let data : FixedArray[Byte] = FixedArray::make(308, 0)
    data.blit_from_bytesview(0, b"\x00\x43\x00\x44\x01\x34\x00\x00\x02\x01\x06")
    data.blit_from_bytesview(12, xid)
    data.blit_from_bytesview(24, ip(primary, 77))
    data.blit_from_bytesview(36, device)
    data.blit_from_bytesview(244, b"\x63\x82\x53\x63\x35\x01")
    data[250] = kind
    data.blit_from_bytesview(
      251, b"\x36\x04\xc0\x00\x02\x32\x01\x04\xff\xff\xff\x00\x33\x04\x00\x00\x00\x3c\xff",
    )
    self.exchange(
      1,
      ipv4(
        ip(primary, 50),
        Bytes::make(4, 255),
        browser_mac,
        17,
        Bytes::from_array(data),
      ),
      wait=120,
    )[0]
  }
  guard deliver(2) is [request, ..] && request.length() > 284 else {
    fail("missing management request")
  }
  assert_eq(request[284], 3)
  assert_eq(request[46:50].to_owned(), xid)
  ignore(deliver(5))
}

///|
async fn Switch::network(self : Switch) -> Unit {
  ignore(self.in_band(primary, "openlepus.test"))
  let server = ip(primary, 9)
  let original = self.state()
  let invalid = change(original, 0)
  invalid[6] = 102
  ignore(self.state(body=Bytes::from_array(invalid), status=400))
  let candidate = self.configure_scope(0, server, "edge", 3, 1, 120, 123, 90)
  ignore(self.in_band(server, "edge.test"))
  ignore(self.in_band(primary, "openlepus.test", allowed=false))
  ignore(self.post(candidate, 0, 1))
  self.boot()
  ignore(self.in_band(server, "edge.test"))
  let offer = self.single(dhcp_packet(1, 1, 811, seconds=150, server~))
  assert_true(offer.length() > 61)
  let assigned = offer[61].to_int()
  assert_true(assigned >= 120 && assigned <= 123)
  let ack = self.single(
    dhcp_packet(1, 3, 811, requested=assigned, seconds=150, server~),
  )
  assert_true(ack.length() > 284)
  assert_eq(ack[284], 5)
  assert_eq(ack[61].to_int(), assigned)
  assert_true(ack.find(b"\x33\x04\x00\x00\x00\x5a") is Some(_))
  assert_true(ack.find(b"\x06\x04" + server) is Some(_))
  dns((_, wire) => self.single(wire), server, 1, assigned, label="edge")
  let off = change(self.state(), 0)
  off[5] = 0
  let disabled = self.state(body=Bytes::from_array(off))
  assert_eq(self.single(dhcp_packet(1, 1, 811, server~)), b"")
  dns(
    (_, wire) => self.single(wire),
    server,
    1,
    assigned,
    label="edge",
    isolated=true,
  )
  ignore(self.post(disabled, 0, 2))
  dns((_, wire) => self.single(wire), server, 1, assigned, label="edge")
  let auto = change(self.state(), 0)
  auto[5] = 6
  let automatic = self.state(body=Bytes::from_array(auto))
  self.auto_ip()
  @async.sleep(500)
  ignore(self.in_band(ip(primary, 77), "edge.test"))
  ignore(self.post(automatic, 0, 2))
  ignore(self.in_band(server, "edge.test"))
  let moved = change(self.state(), 0)
  moved.blit_from_bytesview(12, @lab.word(10))
  ignore(self.state(body=Bytes::from_array(moved)))
  ignore(self.in_band(server, "edge.test", allowed=false))
  @async.sleep(16500)
  ignore(self.in_band(server, "edge.test"))
  self.legacy_flash()
}

///|
async fn Switch::legacy_flash(self : Switch) -> Unit {
  self.stop()
  let record = {
    let file = @fs.open(self.media, mode=ReadOnly)
    defer file.close()
    file.read_exactly(212).to_fixedarray()
  }
  assert_eq(record[3], 3)
  for version in [2, 1] {
    self.stop()
    record[3] = version.to_byte()
    if version == 2 {
      record[135] = 0
      let sum = @crc32.checksum(Bytes::from_array(record)[:136])
      record.blit_from_bytesview(136, dword(sum.reinterpret_as_int()))
      record.blit_from_bytesview(140, b"SAVE")
    }
    for i in (if version == 2 { 144 } else { 116 })..<212 {
      record[i] = 255
    }
    {
      let file = @fs.open(self.media, mode=ReadWrite)
      defer file.close()
      file.write(Bytes::from_array(record))
    }
    self.boot()
    let state = self.state()
    assert_eq(@lab.u16(state, 88), 1)
    if version == 2 {
      assert_eq(state[983], 9)
      assert_eq(state[984:987].to_owned(), b"\xc0\x00\x02")
      for slot in 1..<4 {
        assert_eq(state[964 + 1224 * slot] & 16, 16)
      }
    } else {
      assert_eq(state[983], 1)
      let edit = change(state, 0)
      edit[5] = 7
      ignore(self.state(body=Bytes::from_array(edit), status=400))
      edit[5] = 3
      edit[6] = edit[7]
      ignore(self.state(body=Bytes::from_array(edit), status=400))
    }
  }
}

///|
async fn Switch::configure_scope(
  self : Switch,
  slot : Int32,
  server : Bytes,
  name : String,
  flags : Int32,
  vlan : Int32,
  first : Int32,
  last : Int32,
  ttl : Int32,
) -> Bytes {
  let edit = change(self.state(), slot)
  edit[5] = flags.to_byte()
  edit[6] = server[3]
  edit[7] = first.to_byte()
  edit[8] = last.to_byte()
  edit[9] = name.length().to_byte()
  edit.blit_from_bytesview(10, @lab.word(ttl))
  edit.blit_from_bytesview(12, @lab.word(vlan))
  edit.blit_from_bytesview(14, Bytes::make(10, 0))
  edit.blit_from_bytesview(14, @utf8.encode(name))
  edit.blit_from_bytesview(24, server[:3])
  self.state(body=Bytes::from_array(edit))
}
