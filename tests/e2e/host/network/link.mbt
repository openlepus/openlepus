///|
pub let router_ip = b"\x0a\x2a\x00\x01"

///|
pub let all = b"\xff\xff\xff\xff\xff\xff"

///|
pub struct Link {
  socket : @socket.Tcp
  mut gateway : Bytes
  mut seq : Int32
  ethernet_id : Bool
  reference : Bool
  last : Byte
  timeout : Int32
}

///|
pub fn client(n : Int32) -> Bytes {
  @lab.join_bytes([b"\x52\x54\x00\x00\x13", Bytes::from_array([n.to_byte()])])
}

///|
pub async fn frame(s : @socket.Tcp, data : Bytes) -> Unit {
  guard data.length() <= 65535 else { fail("oversize QEMU frame") }
  s.write(@lab.join_bytes([b"\x00\x00", @lab.word(data.length()), data]))
}

///|
pub async fn packet(s : @socket.Tcp) -> Bytes {
  let prefix = s.read_exactly(4)
  assert_eq(@lab.u16(prefix, 0), 0)
  s.read_exactly(@lab.u16(prefix, 2))
}

///|
pub async fn udp(
  s : @socket.Tcp,
  src : Bytes,
  dst : Bytes,
  ip : Bytes,
  target : Bytes,
  from_port : Int32,
  to_port : Int32,
  data : Bytes,
) -> Unit {
  let head = @lab.join_bytes([
    b"\x45\x00",
    @lab.word(data.length() + 28),
    b"\x00\x00\x00\x00\x40\x11",
  ])
  frame(
    s,
    @lab.join_bytes([
      dst,
      src,
      b"\x08\x00",
      head,
      @lab.checksum(@lab.join_bytes([head, ip, target])),
      ip,
      target,
      @lab.word(from_port),
      @lab.word(to_port),
      @lab.word(data.length() + 8),
      b"\x00\x00",
      data,
    ]),
  )
}

///|
pub async fn Link::receive(
  l : Link,
  n : Int32,
  addr : Bytes,
  port : Int32,
  src~ : Bytes = router_ip,
) -> Bytes {
  @async.with_timeout(l.timeout, () => {
    for ;; {
      let f = packet(l.socket)
      if f.length() < 42 {
        continue
      }
      if @lab.u16(f, 12) == 0x806 &&
        f[38:42] == addr[:] &&
        f[6:12] == l.gateway[:] {
        if @lab.u16(f, 20) == 1 {
          frame(
            l.socket,
            @lab.join_bytes([
              l.gateway,
              client(n),
              b"\x08\x06\x00\x01\x08\x00\x06\x04\x00\x02",
              client(n),
              addr,
              l.gateway,
              router_ip,
            ]),
          )
        } else if port == 0 && f[28:32] == router_ip[:] {
          break f[22:28].to_owned()
        }
      }
      if @lab.u16(f, 12) != 0x800 || f[23] != 17 || @lab.u16(f, 34) != port {
        continue
      }
      if l.gateway.length() == 0 {
        assert_eq(f[6] & 3, 2)
        l.gateway = f[6:12].to_owned()
      }
      assert_true(f[6:12] == l.gateway[:] && f[26:30] == src[:])
      let dst = if addr == b"\xff\xff\xff\xff" { all } else { client(n) }
      assert_true(f[:6] == dst[:] && f[30:34] == addr[:])
      assert_eq(@lab.u16(f, 36), if port == 67 { 68 } else { 49156 })
      let end = 34 + @lab.u16(f, 38)
      assert_true(end >= 42 && end <= f.length())
      break f[42:end].to_owned()
    }
  })
}

///|
pub async fn Link::resolve(l : Link, n : Int32, addr : Bytes) -> Unit {
  frame(
    l.socket,
    @lab.join_bytes([
      all,
      client(n),
      b"\x08\x06\x00\x01\x08\x00\x06\x04\x00\x01",
      client(n),
      addr,
      Bytes::make(6, 0),
      router_ip,
    ]),
  )
  assert_eq(l.receive(n, addr, 0), l.gateway)
}

///|
pub async fn Link::request(
  l : Link,
  n : Int32,
  name : String,
  kind : Int32,
  addr : Bytes?,
  selected~ : Bool = false,
  unicast~ : Bool = false,
  nak~ : Bool = false,
  seconds? : Int32,
  original? : (Int32, Int64),
  silent~ : Bool = false,
  omit_id~ : Bool = false,
) -> Bytes {
  let mac = client(n)
  let id = @lab.join_bytes([
    if !l.ethernet_id && n is (10 | 1) {
      @lab.join_bytes([
        b"\xff\x00\x00\x00",
        Bytes::from_array([n.to_byte()]),
        b"\x00\x03\x00\x01",
      ])
    } else {
      b"\x01"
    },
    mac,
  ])
  if !(kind == 3 && selected) {
    l.seq += 1
  }
  let xid = @lab.join_bytes([b"OL", @lab.word(l.seq)])
  let ip = if unicast { addr.unwrap() } else { Bytes::make(4, 0) }
  let msg = @lab.join_bytes([
    b"\x01\x01\x06\x00",
    xid,
    if unicast {
      Bytes::make(4, 0)
    } else {
      b"\x00\x00\x80\x00"
    },
    ip,
    Bytes::make(12, 0),
    mac,
    Bytes::make(202, 0),
    b"\x63\x82\x53\x63\x35\x01",
    Bytes::from_array([kind.to_byte()]),
    if omit_id {
      b""
    } else {
      @lab.join_bytes([Bytes::from_array([61, id.length().to_byte()]), id])
    },
    if name == "" {
      b""
    } else {
      @lab.join_bytes([
        Bytes::from_array([12, name.length().to_byte()]),
        @utf8.encode(name),
      ])
    },
    if selected {
      @lab.join_bytes([b"\x36\x04", router_ip])
    } else {
      b""
    },
    if addr is Some(a) && !unicast {
      @lab.join_bytes([b"\x32\x04", a])
    } else {
      b""
    },
    if kind is (4 | 7) {
      b""
    } else {
      b"\x37\x06\x01\x03\x06\x3a\x3b\x3d"
    },
    if seconds is Some(sec) {
      @lab.join_bytes([b"\x33\x04\x00\x00", @lab.word(sec)])
    } else {
      b""
    },
    b"\xff",
  ])
  let dest = if unicast { router_ip } else { b"\xff\xff\xff\xff" }
  let start = if original is Some((_, time)) { time } else { @async.now() }
  udp(
    l.socket,
    mac,
    if unicast {
      l.gateway
    } else {
      all
    },
    ip,
    dest,
    68,
    67,
    @lab.join_bytes([
      msg,
      Bytes::make(if msg.length() < 300 { 300 - msg.length() } else { 0 }, 0),
    ]),
  )
  if silent {
    l.quiet()
    return ip
  }
  if kind is (4 | 7) {
    return ip
  }
  let r = l.receive(n, if unicast { ip } else { dest }, 67)
  assert_true(
    r.length() >= 240 &&
    r[:3] == b"\x02\x01\x06"[:] &&
    r[4:8] == xid[:] &&
    r[28:34] == mac[:] &&
    r[236:240] == b"\x63\x82\x53\x63"[:],
  )
  let opts = @lab.dhcp_options(r)
  assert_eq(
    opts[53],
    if nak {
      b"\x06"
    } else if kind == 1 {
      b"\x02"
    } else {
      b"\x05"
    },
  )
  assert_eq(opts.get(61), if l.reference || omit_id { None } else { Some(id) })
  if nak || kind == 8 {
    assert_eq(r[16:20].to_owned(), Bytes::make(4, 0))
    assert_eq(opts[54], router_ip)
    for key in [51, 58, 59] {
      assert_false(opts.contains(key))
    }
    if nak {
      return Bytes::make(4, 0)
    }
  }
  for key in [54, 3, 6] {
    assert_eq(opts[key], router_ip)
  }
  assert_eq(opts[1], b"\xff\xff\xff\x00")
  if kind == 8 {
    return Bytes::make(4, 0)
  }
  let lease = timer(opts[51])
  let expected = if original is Some((grant, _)) {
    grant
  } else {
    seconds.unwrap_or(3600)
  }
  if l.reference {
    assert_eq(lease, if expected < 120 { 120 } else { expected })
  } else if kind == 1 {
    assert_eq(lease, expected)
  } else {
    assert_true(
      lease <= expected &&
      lease >= expected - ((@async.now() - start + 999L) / 1000L).to_int(),
    )
  }
  let t1 = timer(opts[58])
  let t2 = timer(opts[59])
  assert_true(0 < t1 && t1 < t2 && t2 < lease)
  if !l.reference || !unicast {
    assert_eq(t1, lease / 2)
    assert_eq(t2, lease * 7 / 8)
  }
  let result = r[16:20].to_owned()
  assert_true(
    result[:3] == router_ip[:3] && result[3] >= 100 && result[3] <= l.last,
  )
  if kind == 3 {
    assert_eq(result, addr.unwrap())
  }
  result
}

///|
pub async fn Link::bind(
  l : Link,
  n : Int32,
  name : String,
  requested? : Bytes,
  omit_id~ : Bool = false,
  seconds? : Int32,
) -> Bytes {
  let ip = l.request(n, name, 1, requested, seconds?, omit_id~)
  ignore(l.request(n, name, 3, Some(ip), selected=true, seconds?, omit_id~))
  l.resolve(n, ip)
  ip
}

///|
pub fn question(seq : Int32, name : String, kind~ : Int32 = 1) -> Bytes {
  let parts = [@lab.word(seq), b"\x01\x00\x00\x01", Bytes::make(6, 0)]
  for label in name.split(".") {
    parts.push(Bytes::from_array([label.length().to_byte()]))
    parts.push(@utf8.encode(label.to_owned()))
  }
  parts.append([b"\x00", @lab.word(kind), b"\x00\x01"])
  @lab.join_bytes(parts)
}

///|
pub fn answer(
  q : Bytes,
  value : Bytes?,
  auth~ : Bool = true,
  nodata~ : Bool = false,
) -> Bytes {
  @lab.join_bytes([
    q[:2].to_owned(),
    if auth {
      b"\x85"
    } else {
      b"\x81"
    },
    if value is Some(_) {
      b"\x80\x00\x01\x00\x01"
    } else if nodata {
      b"\x80\x00\x01\x00\x00"
    } else if auth {
      b"\x83\x00\x01\x00\x00"
    } else {
      b"\x82\x00\x01\x00\x00"
    },
    Bytes::make(4, 0),
    q[12:].to_owned(),
    if value is Some(ip) {
      @lab.join_bytes([b"\xc0\x0c\x00\x01\x00\x01\x00\x00\x00\x00\x00\x04", ip])
    } else {
      b""
    },
  ])
}

///|
pub async fn Link::lookup(
  l : Link,
  n : Int32,
  addr : Bytes,
  name : String,
  value : Bytes?,
  previous? : Bytes,
  timeout~ : Int32 = 5000,
  aaaa~ : Bool = false,
) -> Unit {
  @async.with_timeout(timeout, () => {
    for ;; {
      l.seq += 1
      let q = question(
        l.seq,
        if name.contains(".") {
          name
        } else {
          name + ".lan.test"
        },
        kind=if aaaa { 28 } else { 1 },
      )
      udp(l.socket, client(n), l.gateway, addr, router_ip, 49156, 53, q)
      let result = l.receive(n, addr, 53)
      if result == answer(q, value, nodata=aaaa) {
        break
      }
      guard value is Some(_) || previous is Some(_) else {
        fail(
          "unexpected DNS response for " + name + ": " + Show::to_string(result),
        )
      }
      assert_eq(result, answer(q, previous))
      @async.sleep(60)
    }
  })
}

///|
/// Check for late or duplicate service replies before closing the stream.
pub async fn Link::quiet(self : Link) -> Unit {
  let reply = @async.with_timeout_opt(600, () => {
    for ;; {
      let f = packet(self.socket)
      if f.length() >= 42 &&
        @lab.u16(f, 12) == 0x800 &&
        f[23] == 17 &&
        @lab.u16(f, 34) is (53 | 67) {
        break true
      }
    }
  })
  guard reply is None else { fail("unexpected LAN service reply") }
}

///|
pub fn Link::new(
  socket : @socket.Tcp,
  gateway : Bytes,
  seq~ : Int32 = 0,
  ethernet_id~ : Bool = false,
  reference~ : Bool = false,
  last~ : Byte = 150,
  timeout~ : Int32 = 12000,
) -> Link {
  { socket, gateway, seq, ethernet_id, reference, last, timeout, }
}

///|
pub fn Link::next_id(self : Link) -> Int32 {
  self.seq += 1
  self.seq
}

///|
fn timer(data : Bytes) -> Int32 raise {
  guard data.length() == 4 && @lab.u16(data, 0) == 0 else {
    fail("invalid lease timer")
  }
  @lab.u16(data, 2)
}
