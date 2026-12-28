///|
/// Independent Ethernet peer for QEMU's length-prefixed stream. The only
/// host listener is an ephemeral loopback socket. No host DHCP is involved.
priv struct WiredPeer {
  mac : Bytes
  xid : Bytes
  dns_id : Int32
}

///|
let gateway : Bytes = b"\x52\x54\x00\x00\x12\x01"

///|
let server : Bytes = @network.router_ip

///|
let broadcast : Bytes = @network.all

///|
fn WiredPeer::dhcp(self : WiredPeer, id : Bytes, requested : Bytes?) -> Bytes {
  let options = match requested {
    None => b""
    Some(ip) => @lab.join_bytes([b"\x32\x04", ip, b"\x36\x04", server])
  }
  let msg = @lab.join_bytes([
    b"\x01\x01\x06\x00",
    self.xid,
    b"\x00\x00\x80\x00",
    Bytes::make(16, 0),
    self.mac,
    Bytes::make(202, 0),
    b"\x63\x82\x53\x63\x35\x01",
    if requested is None {
      b"\x01"
    } else {
      b"\x03"
    },
    b"\x3d",
    Bytes::from_array([id.length().to_byte()]),
    id,
    options,
    b"\x37\x06\x01\x03\x06\x3a\x3b\x3d\xff",
  ])
  @lab.join_bytes([msg, Bytes::make(300 - msg.length(), 0)])
}

///|
async fn WiredPeer::receive(
  self : WiredPeer,
  socket : @socket.Tcp,
  port : Int32,
  address? : Bytes,
) -> Bytes {
  @async.with_timeout(10000, () => {
    for ;; {
      let frame = @network.packet(socket)
      if frame.length() < 42 {
        continue
      }
      if @lab.u16(frame, 12) == 0x806 &&
        address is Some(ip) &&
        frame[6:12] == gateway[:] &&
        frame[38:42] == ip[:] {
        if @lab.u16(frame, 20) == 1 {
          socket.write(
            @lab.join_bytes([
              b"\x00\x00\x00\x2a",
              gateway,
              self.mac,
              b"\x08\x06\x00\x01\x08\x00\x06\x04\x00\x02",
              self.mac,
              ip,
              gateway,
              frame[28:32].to_owned(),
            ]),
          )
        } else if @lab.u16(frame, 20) == 2 && frame[28:32] == server[:] {
          assert_eq(port, 0)
          break frame[22:28].to_owned()
        }
      }
      if @lab.u16(frame, 12) != 0x800 || frame[23] != 17 {
        continue
      }
      let offset = 14 + (frame[14].to_int() & 15) * 4
      if offset + 8 > frame.length() || !(@lab.u16(frame, offset) is (67 | 53)) {
        continue
      }
      assert_eq(@lab.u16(frame, offset), port)
      assert_eq(
        @lab.u16(frame, offset + 2),
        if port == 67 {
          68
        } else {
          49156
        },
      )
      assert_true(frame[6:12] == gateway[:] && frame[26:30] == server[:])
      let dest = if port == 67 { broadcast } else { self.mac }
      let target = address.unwrap_or(b"\xff\xff\xff\xff")
      assert_true(frame[:6] == dest[:] && frame[30:34] == target[:])
      let n = @lab.u16(frame, offset + 4)
      guard n >= 8 && offset + n <= frame.length() else {
        fail("invalid UDP length")
      }
      break frame[offset + 8:offset + n].to_owned()
    }
  })
}

///|
async fn WiredPeer::exchange(
  self : WiredPeer,
  socket : @socket.Tcp,
  id : Bytes,
  requested : Bytes?,
) -> Bytes {
  let start = @async.now()
  @network.udp(
    socket,
    self.mac,
    broadcast,
    Bytes::make(4, 0),
    Bytes::make(4, 255),
    68,
    67,
    self.dhcp(id, requested),
  )
  let msg = self.receive(socket, 67)
  guard msg.length() >= 240 &&
    msg[:3] == b"\x02\x01\x06"[:] &&
    msg[4:8] == self.xid[:] &&
    msg[236:240] == b"\x63\x82\x53\x63"[:] &&
    msg[28:34] == self.mac[:] else {
    fail("unexpected BOOTP reply")
  }
  let opts = @lab.dhcp_options(msg)
  let native = @lab.profile() is ("native" | "dhcp")
  assert_eq(
    opts.get(53),
    Some(if requested is None { b"\x02" } else { b"\x05" }),
  )
  assert_eq(opts.get(54), Some(server))
  assert_eq(opts.get(61), if native { Some(id) } else { None })
  let ip = msg[16:20].to_owned()
  assert_true(ip[:3] == server[:3] && ip[3] >= 100 && ip[3] <= 150)
  if requested is Some(expected) {
    assert_eq(ip, expected)
  }
  fn seconds(code : Int32) -> Int32 raise {
    guard opts.get(code) is Some(value) &&
      value.length() == 4 &&
      @lab.u16(value, 0) == 0 else {
      fail("invalid lease timer")
    }
    @lab.u16(value, 2)
  }
  let lease = seconds(51)
  let slack = if native && requested is Some(_) {
    ((@async.now() - start + 999L) / 1000L).to_int()
  } else {
    0
  }
  assert_true(lease <= 3600 && lease >= 3600 - slack)
  assert_eq(seconds(58), lease / 2)
  assert_eq(seconds(59), lease * 7 / 8)
  assert_eq(opts.get(1), Some(b"\xff\xff\xff\x00"))
  for code in [3, 6] {
    assert_eq(opts.get(code), Some(server))
  }
  let order = opts.keys().filter(k => k == 1 || k == 3).to_array()
  assert_eq(order, [1, 3])
  ip
}

///|
async fn WiredPeer::verify(
  self : WiredPeer,
  socket : @socket.Tcp,
  prefix : Bytes,
) -> Bytes {
  let mac = self.mac
  let id = @lab.join_bytes([prefix, mac])
  let offer = self.exchange(socket, id, None)
  let address = self.exchange(socket, id, Some(offer))
  socket.write(
    @lab.join_bytes([
      b"\x00\x00\x00\x2a",
      broadcast,
      mac,
      b"\x08\x06\x00\x01\x08\x00\x06\x04\x00\x01",
      mac,
      address,
      Bytes::make(6, 0),
      server,
    ]),
  )
  assert_eq(self.receive(socket, 0, address~), gateway)
  let name = b"\x05ready\x09openlepus\x04test\x00"
  for n in [1, 2] {
    let query = @lab.join_bytes([
      @lab.word(self.dns_id + n),
      @lab.word(0),
      @lab.word(n),
      Bytes::make(6, 0),
      name,
      @lab.word(16),
      @lab.word(1),
      if n == 1 {
        b""
      } else {
        @lab.join_bytes([name, @lab.word(1), @lab.word(1)])
      },
    ])
    @network.udp(socket, mac, gateway, address, server, 49156, 53, query)
    let reply = self.receive(socket, 53, address~)
    guard reply.length() >= 12 else { fail("short DNS response") }
    assert_eq(@lab.u16(reply, 0), self.dns_id + n)
    let code = reply[3].to_int() & 15
    if n == 1 {
      assert_eq(code, 0)
      assert_eq(@lab.u16(reply, 6), 1)
      assert_true(reply[:].has_suffix(b"\x05wired"))
    } else if @lab.profile() is ("dns" | "native") {
      assert_eq(code, 1)
    } else {
      assert_true(code is (1 | 5))
    }
  }
  address
}

///|
async test "wired device serves DHCP client types 1 and 255 and DNS on one link" {
  isolated((group, dir) => {
    let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer listener.close()
    let router = boot_wired(group, dir, peer=listener.local_addr().port)
    defer @async.protect_from_cancel(() => router.stop())
    ready(router, "routing ready wan=eth1 lan=eth0")
    let socket = listener.accept()
    defer socket.close()
    // Complete each exchange before the next peer reads the shared stream.
    let ethernet : WiredPeer = {
      mac: @network.client(10),
      xid: b"OLP\x01",
      dns_id: 0x7100,
    }
    let duid : WiredPeer = {
      mac: @network.client(11),
      xid: b"OLP\xff",
      dns_id: 0x7200,
    }
    let first = ethernet.verify(socket, b"\x01")
    let second = duid.verify(socket, b"\xff\x00\x00\x00\x0b\x00\x03\x00\x01")
    assert_not_eq(first, second)
  })
}
