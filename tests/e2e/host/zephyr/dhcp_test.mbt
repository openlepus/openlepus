///|
let device = b"\x02\x00\x00\x00\x07\x01"

///|
let primary = b"\xc0\x00\x02\x01"

///|
fn client(n : Int32) -> Bytes {
  b"\x02\x00\x00\x00\x01" + Bytes::from_array([n.to_byte()])
}

///|
fn ip(server : Bytes, id : Int32) -> Bytes {
  server[0:3].to_owned() + Bytes::from_array([id.to_byte()])
}

///|
fn tag(frame : Bytes, vid : Int32) -> Bytes {
  @lab.join_bytes([
    frame[:12].to_owned(),
    b"\x81\x00",
    @lab.word(vid),
    frame[12:].to_owned(),
  ])
}

///|
fn dhcp_packet(
  n : Int32,
  kind : Int32,
  xid : Int32,
  address~ : Int32 = 0,
  requested~ : Int32 = 0,
  seconds~ : Int32 = 60,
  server~ : Bytes = primary,
  corrupt~ : Bool = false,
) -> Bytes {
  let from = if address == 0 { Bytes::make(4, 0) } else { ip(server, address) }
  let target = if address == 0 { Bytes::make(4, 255) } else { server }
  let head = b"\x45\x00\x01\x48\x00\x00\x00\x00\x40\x11"
  let sum = @lab.checksum(head + from + target).to_fixedarray()
  if corrupt {
    sum[1] = sum[1] ^ 1
  }
  let boot : FixedArray[Byte] = FixedArray::make(300, 0)
  boot.blit_from_bytesview(0, b"\x01\x01\x06")
  boot.blit_from_bytesview(4, dword(xid))
  if address == 0 {
    boot[10] = 128
  }
  boot.blit_from_bytesview(12, from)
  boot.blit_from_bytesview(28, client(n))
  let options = [
    b"\x63\x82\x53\x63\x35\x01",
    Bytes::from_array([kind.to_byte()]),
  ]
  if requested != 0 {
    options.push(b"\x32\x04" + ip(server, requested))
  }
  if requested != 0 || kind == 7 {
    options.push(b"\x36\x04" + server)
  }
  if kind != 7 {
    options.push(b"\x33\x04\x00\x00" + @lab.word(seconds))
  }
  options.push(b"\xff")
  boot.blit_from_bytesview(236, @lab.join_bytes(options))
  @lab.join_bytes([
    if address == 0 {
      @network.all
    } else {
      device
    },
    client(n),
    b"\x08\x00",
    head,
    Bytes::from_array(sum),
    from,
    target,
    b"\x00\x44\x00\x43\x01\x34\x00\x00",
    Bytes::from_array(boot),
  ])
}

///|
async fn Switch::dhcp(self : Switch) -> Unit {
  let mut vlan = false
  let mut xid = 42
  async fn exchange(id : Int32, frame : Bytes) -> Bytes {
    let packets = self.exchange(id, frame, wait=80, uart=true)
    if vlan {
      assert_eq(id, 1)
      assert_eq(packets, [[], [frame], [], [frame], [tag(frame, 10)]])
    } else if frame[0] != 255 {
      for i, data in packets {
        if i != id - 1 {
          assert_eq(data, [])
        }
      }
    }
    guard packets[id - 1].length() <= 1 else { fail("duplicate response") }
    packets[id - 1].last().unwrap_or(b"")
  }
  async fn send(
    id : Int32,
    kind : Int32,
    expected : Int32,
    addr : Int32,
    wanted : Int32,
    seconds : Int32,
  ) -> Int32 {
    let reply = exchange(
      id,
      dhcp_packet(
        id,
        kind,
        xid,
        address=addr,
        requested=wanted,
        seconds~,
        corrupt=xid == 42,
      ),
    )
    if expected == 0 {
      assert_eq(reply, b"")
      return 0
    }
    guard reply.length() >= 282 else { fail("missing DHCP reply") }
    assert_eq(
      reply[:6].to_owned(),
      if addr != 0 && expected != 6 {
        client(id)
      } else {
        @network.all
      },
    )
    assert_eq(reply[6:12].to_owned(), device)
    assert_eq(@lab.checksum(reply[14:34].to_owned()), b"\x00\x00")
    assert_eq(reply[26:30].to_owned(), primary)
    assert_eq(reply[34:38].to_owned(), b"\x00\x43\x00\x44")
    let boot = reply[42:].to_owned()
    assert_eq(boot[0], 2)
    assert_eq(boot[4:8].to_owned(), b"\x00\x00" + @lab.word(xid))
    assert_eq(boot[28:34].to_owned(), client(id))
    assert_eq(boot[236:240].to_owned(), b"\x63\x82\x53\x63")
    let options : Map[Int32, Bytes] = Map([])
    let mut i = 240
    while i < boot.length() && boot[i] != 255 {
      let key = boot[i].to_int()
      i += 1
      if key == 0 {
        continue
      }
      guard i < boot.length() else { fail("short option") }
      let size = boot[i].to_int()
      i += 1
      guard i + size <= boot.length() else { fail("truncated option") }
      options[key] = boot[i:i + size].to_owned()
      i += size
    }
    assert_eq(options.get(53), Some(Bytes::from_array([expected.to_byte()])))
    assert_eq(options.get(54), Some(primary))
    if expected == 6 {
      return 0
    }
    assert_eq(options.get(1), Some(b"\xff\xff\xff\x00"))
    assert_false(options.contains(3))
    assert_eq(options.get(6), Some(primary))
    assert_eq(options.get(51), Some(b"\x00\x00" + @lab.word(seconds)))
    assert_eq(boot[16:19].to_owned(), b"\xc0\x00\x02")
    assert_true(boot[19] >= 100 && boot[19] <= 103)
    boot[19].to_int()
  }
  async fn bind(id : Int32, seconds : Int32) -> Int32 {
    xid += 1
    let wanted = send(id, 1, 2, 0, 0, seconds)
    assert_eq(send(id, 3, 5, 0, wanted, seconds), wanted)
    wanted
  }
  ignore(send(1, 1, 0, 0, 0, 60))
  let a = bind(1, 8)
  let arp = b"\x08\x06\x00\x01\x08\x00\x06\x04\x00"
  let answer = exchange(
    1,
    @lab.join_bytes([
      @network.all,
      client(1),
      arp,
      b"\x01",
      client(1),
      ip(primary, a),
      Bytes::make(6, 0),
      primary,
      Bytes::make(18, 0),
    ]),
  )
  assert_true(answer.length() >= 42)
  assert_eq(
    answer[:42].to_owned(),
    @lab.join_bytes([
      client(1),
      device,
      arp,
      b"\x02",
      device,
      primary,
      client(1),
      ip(primary, a),
    ]),
  )
  xid += 1
  assert_eq(send(1, 3, 5, a, 0, 60), a)
  dns(exchange, primary, 1, a)
  xid += 1
  ignore(send(2, 3, 6, 0, a, 60))
  let b = bind(2, 60)
  let c = bind(3, 60)
  let d = bind(4, 8)
  assert_eq(Set::from_array([a, b, c, d]).length(), 4)
  ignore(send(5, 1, 0, 0, 0, 60))
  ignore(send(1, 7, 0, a, 0, 60))
  assert_eq(bind(5, 60), a)
  @async.sleep(8500)
  assert_eq(bind(1, 60), d)
  for (profile, id, addr) in [("D", 2, b), ("V", 1, d)] {
    self.uart = ""
    self.vm.unwrap().machine.child.stdin.write(@utf8.encode(profile))
    @async.with_timeout(5000, () => {
      while !self.uart.contains("P4 profile=" + profile) {
        @async.sleep(20)
      }
    })
    vlan = profile == "V"
    dns(exchange, primary, id, addr, isolated=true)
    ignore(send(id, 1, 0, 0, 0, 60))
  }
}
