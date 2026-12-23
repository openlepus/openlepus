///|
/// Independent Ethernet peer for QEMU's length-prefixed stream. The only
/// host listener is an ephemeral loopback socket. No host DHCP is involved.
let mac : Bytes = b"\x52\x54\x00\x00\x13\x0a"

///|
let gateway : Bytes = b"\x52\x54\x00\x00\x12\x01"

///|
let server : Bytes = b"\x0a\x2a\x00\x01"

///|
let broadcast : Bytes = b"\xff\xff\xff\xff\xff\xff"

///|
fn join_bytes(parts : Array[Bytes]) -> Bytes {
  let buf = @buffer.Buffer()
  for bytes in parts {
    buf.write_bytesview(bytes)
  }
  buf.to_bytes()
}

///|
fn u16(raw : Bytes, offset : Int32) -> Int32 {
  raw[offset].to_int() * 256 + raw[offset + 1].to_int()
}

///|
fn word(value : Int32) -> Bytes {
  Bytes::from_array([(value >> 8).to_byte(), value.to_byte()])
}

///|
fn datagram(payload : Bytes, address? : Bytes) -> Bytes {
  let (dst, src, ip, ports) = match address {
    Some(addr) => (gateway, addr, server, b"\xc0\x04\x00\x35")
    None =>
      (broadcast, b"\x00\x00\x00\x00", b"\xff\xff\xff\xff", b"\x00\x44\x00\x43")
  }
  let len = payload.length() + 28
  let header = join_bytes([b"\x45\x00", word(len), b"\x00\x00\x00\x00\x40\x11"])
  let mut sum = 0
  for part in [header, src, ip] {
    for i in 0..<(part.length() / 2) {
      sum += u16(part, i * 2)
    }
  }
  while sum > 65535 {
    sum = (sum & 65535) + (sum >> 16)
  }
  join_bytes([
    b"\x00\x00",
    word(len + 14),
    dst,
    mac,
    b"\x08\x00",
    header,
    word(65535 - sum),
    src,
    ip,
    ports,
    word(len - 20),
    b"\x00\x00",
    payload,
  ])
}

///|
fn dhcp(id : Bytes, requested : Bytes?) -> Bytes {
  let options = match requested {
    None => b""
    Some(ip) => join_bytes([b"\x32\x04", ip, b"\x36\x04", server])
  }
  let msg = join_bytes([
    b"\x01\x01\x06\x00OLP\x01\x00\x00\x80\x00",
    Bytes::make(16, 0),
    mac,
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
  datagram(join_bytes([msg, Bytes::make(300 - msg.length(), 0)]))
}

///|
fn dhcp_options(raw : Bytes) -> Map[Int32, Bytes] raise {
  let fields : Map[Int32, Bytes] = Map([])
  fn parse(data : BytesView) -> Unit raise {
    let mut i = 0
    while i < data.length() {
      let code = data[i].to_int()
      i += 1
      if code == 255 {
        return
      }
      if code == 0 {
        continue
      }
      guard i < data.length() else { fail("missing option length") }
      let n = data[i].to_int()
      i += 1
      guard i + n <= data.length() else { fail("invalid option length") }
      fields[code] = join_bytes([
        fields.get(code).unwrap_or(b""),
        data[i:i + n].to_owned(),
      ])
      i += n
    }
    fail("missing DHCP end")
  }
  parse(raw[240:])
  if fields.get(52) is Some(bits) && bits.length() > 0 {
    if (bits[0] & 1) != 0 {
      parse(raw[108:236])
    }
    if (bits[0] & 2) != 0 {
      parse(raw[44:108])
    }
  }
  fields
}

///|
async fn receive(socket : @socket.Tcp, port : Int32, address? : Bytes) -> Bytes {
  @async.with_timeout(10000, () => {
    for ;; {
      let prefix = socket.read_exactly(4)
      assert_eq(u16(prefix, 0), 0)
      let frame = socket.read_exactly(u16(prefix, 2))
      if frame.length() < 42 {
        continue
      }
      if u16(frame, 12) == 0x806 &&
        address is Some(ip) &&
        frame[6:12] == gateway[:] &&
        frame[38:42] == ip[:] {
        if u16(frame, 20) == 1 {
          socket.write(
            join_bytes([
              b"\x00\x00\x00\x2a",
              gateway,
              mac,
              b"\x08\x06\x00\x01\x08\x00\x06\x04\x00\x02",
              mac,
              ip,
              gateway,
              frame[28:32].to_owned(),
            ]),
          )
        } else if u16(frame, 20) == 2 && frame[28:32] == server[:] {
          assert_eq(port, 0)
          break frame[22:28].to_owned()
        }
      }
      if u16(frame, 12) != 0x800 || frame[23] != 17 {
        continue
      }
      let offset = 14 + (frame[14].to_int() & 15) * 4
      if offset + 8 > frame.length() || !(u16(frame, offset) is (67 | 53)) {
        continue
      }
      assert_eq(u16(frame, offset), port)
      assert_eq(u16(frame, offset + 2), if port == 67 { 68 } else { 49156 })
      assert_true(frame[6:12] == gateway[:] && frame[26:30] == server[:])
      let dest = if port == 67 { broadcast } else { mac }
      let target = address.unwrap_or(b"\xff\xff\xff\xff")
      assert_true(frame[:6] == dest[:] && frame[30:34] == target[:])
      let n = u16(frame, offset + 4)
      guard n >= 8 && offset + n <= frame.length() else {
        fail("invalid UDP length")
      }
      break frame[offset + 8:offset + n].to_owned()
    }
  })
}

///|
async fn exchange(
  socket : @socket.Tcp,
  id : Bytes,
  requested : Bytes?,
) -> Bytes {
  let start = @async.now()
  socket.write(dhcp(id, requested))
  let msg = receive(socket, 67)
  guard msg.length() >= 240 &&
    msg[:3] == b"\x02\x01\x06"[:] &&
    msg[4:8] == b"OLP\x01"[:] &&
    msg[236:240] == b"\x63\x82\x53\x63"[:] &&
    msg[28:34] == mac[:] else {
    fail("unexpected BOOTP reply")
  }
  let opts = dhcp_options(msg)
  let native = profile() is ("native" | "dhcp")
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
      u16(value, 0) == 0 else {
      fail("invalid lease timer")
    }
    u16(value, 2)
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
async fn service_client(kind : Int32) -> Unit {
  isolated((group, dir) => {
    let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer listener.close()
    let router = boot_wired(group, dir, peer=listener.local_addr().port)
    defer @async.protect_from_cancel(() => router.stop())
    ready(router, "routing ready wan=eth1 lan=eth0")
    let socket = listener.accept()
    defer socket.close()
    let id = join_bytes([
      if kind == 1 {
        b"\x01"
      } else {
        b"\xff\x00\x00\x00\x0a\x00\x03\x00\x01"
      },
      mac,
    ])
    let offer = exchange(socket, id, None)
    let address = exchange(socket, id, Some(offer))
    socket.write(
      join_bytes([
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
    assert_eq(receive(socket, 0, address~), gateway)
    let name = b"\x05ready\x09openlepus\x04test\x00"
    for n in [1, 2] {
      let query = join_bytes([
        word(0x7100 + n),
        word(0),
        word(n),
        Bytes::make(6, 0),
        name,
        word(16),
        word(1),
        if n == 1 {
          b""
        } else {
          join_bytes([name, word(1), word(1)])
        },
      ])
      socket.write(datagram(query, address~))
      let reply = receive(socket, 53, address~)
      guard reply.length() >= 12 else { fail("short DNS response") }
      assert_eq(u16(reply, 0), 0x7100 + n)
      let code = reply[3].to_int() & 15
      if n == 1 {
        assert_eq(code, 0)
        assert_eq(u16(reply, 6), 1)
        assert_true(reply[:].has_suffix(b"\x05wired"))
      } else if profile() is ("dns" | "native") {
        assert_eq(code, 1)
      } else {
        assert_true(code is (1 | 5))
      }
    }
  })
}

///|
async test "wired device answers DHCP client type 1 and DNS on the same link" {
  service_client(1)
}

///|
async test "wired device answers DHCP client type 255 and DNS on the same link" {
  service_client(255)
}
