///|
/// A request kept on the host so retransmissions use the exact same
/// transaction ID and wire bytes. Several requests can be in flight.
pub struct Exchange {
  n : Int32
  xid : Bytes
  kind : Int32
  id : Bytes
  ci : Bytes?
  wanted : Bytes?
  flood : Bool
  unicast : Bool
  router : Bool
  seconds : Int32?
  payload : Bytes
  sent : Int64
}

///|
fn field(code : Byte, part : Bytes) -> Bytes {
  @lab.join_bytes([Bytes::from_array([code, part.length().to_byte()]), part])
}

///|
pub fn duid(n : Int32) -> Bytes {
  @lab.join_bytes([
    b"\xff\x00\x00\x00",
    Bytes::from_array([n.to_byte()]),
    b"\x00\x03\x00\x01",
    client(n),
  ])
}

///|
pub async fn Link::transmit(l : Link, req : Exchange) -> Unit {
  udp(
    l.socket,
    client(req.n),
    if req.unicast {
      l.gateway
    } else {
      all
    },
    req.ci.unwrap_or(Bytes::make(4, 0)),
    if req.unicast {
      l.scope.server
    } else {
      b"\xff\xff\xff\xff"
    },
    68,
    67,
    req.payload,
  )
}

///|
pub async fn Link::send_dhcp(
  l : Link,
  n : Int32,
  kind : Int32,
  id? : Bytes,
  name~ : String = "",
  ci? : Bytes,
  wanted? : Bytes,
  server? : Bytes,
  xid? : Bytes,
  flood~ : Bool = true,
  unicast~ : Bool = false,
  split~ : Bool = false,
  invalid~ : Bool = false,
  large~ : Bool = false,
  router~ : Bool = true,
  seconds? : Int32,
) -> Exchange {
  let key = id.unwrap_or(@lab.join_bytes([b"\x01", client(n)]))
  let transaction = match xid {
    Some(x) => x
    None => @lab.join_bytes([b"OL", @lab.word(l.next_id())])
  }
  let sname = if split {
    @lab.join_bytes([field(61, key[7:].to_owned()), b"\xff"])
  } else {
    b""
  }
  let file = if split {
    @lab.join_bytes([field(61, key[4:7].to_owned()), b"\xff"])
  } else {
    b""
  }
  let flag = flood && ci is None
  let parts = [
    b"\x01\x01\x06\x00",
    transaction,
    if flag {
      b"\x00\x00\x80\x00"
    } else {
      Bytes::make(4, 0)
    },
    ci.unwrap_or(Bytes::make(4, 0)),
    Bytes::make(12, 0),
    client(n),
    Bytes::make(10, 0),
    sname,
    Bytes::make(64 - sname.length(), 0),
    file,
    Bytes::make(128 - file.length(), 0),
    b"\x63\x82\x53\x63\x35\x01",
    Bytes::from_array([kind.to_byte()]),
  ]
  if split {
    parts.append([
      b"\x34\x01\x03",
      field(61, key[:3].to_owned()),
      b"\xe0\x02\x07\x08",
      field(61, key[3:4].to_owned()),
    ])
  } else {
    for i = 0; i < key.length(); i = i + 255 {
      parts.push(field(61, key[i:Int32::min(i + 255, key.length())].to_owned()))
    }
  }
  if large {
    parts.push(field(57, @lab.word(1500)))
  }
  if name != "" {
    parts.push(field(12, @utf8.encode(name)))
  }
  if wanted is Some(w) {
    parts.push(field(50, w))
  }
  if server is Some(s) {
    parts.push(field(54, s))
  }
  if !(kind is (4 | 7)) {
    parts.push(
      field(55, if router { b"\x01\x03\x06\x3a\x3b\x3d" } else { b"\x01\x06" }),
    )
  }
  if seconds is Some(t) {
    parts.push(field(51, @lab.join_bytes([b"\x00\x00", @lab.word(t)])))
  }
  if invalid {
    parts.push(b"\x32\x03\x01\x02\x03")
  }
  parts.push(b"\xff")
  let msg = @lab.join_bytes(parts)
  let payload = if msg.length() < 300 {
    @lab.join_bytes([msg, Bytes::make(300 - msg.length(), 0)])
  } else {
    msg
  }
  let req : Exchange = {
    n,
    xid: transaction,
    kind,
    id: key,
    ci,
    wanted,
    flood: flag,
    unicast,
    router,
    seconds,
    payload,
    sent: @async.now(),
  }
  l.transmit(req)
  req
}

///|
/// Handle independent ARP probes while collecting DHCP responses. A static
/// peer stays reachable even when the dynamic pool is exhausted.
pub async fn Link::next_response(
  l : Link,
  owners : Map[Bytes, Int32],
  probes : Array[Bytes],
  timeout~ : Int32 = 10000,
) -> Bytes {
  @async.with_timeout(timeout, () => {
    for ;; {
      let frame_in = packet(l.socket)
      if frame_in.length() < 42 {
        continue
      }
      let f = frame_in
      if @lab.u16(f, 12) == 0x806 &&
        @lab.u16(f, 20) == 1 &&
        f[6:12] == l.gateway[:] {
        let target = f[38:42].to_owned()
        probes.push(target)
        if owners.get(target) is Some(n) {
          frame(
            l.socket,
            @lab.join_bytes([
              l.gateway,
              client(n),
              b"\x08\x06\x00\x01\x08\x00\x06\x04\x00\x02",
              client(n),
              target,
              l.gateway,
              f[28:32].to_owned(),
            ]),
          )
        }
      }
      if @lab.u16(f, 12) == 0x800 && f[23] == 17 && @lab.u16(f, 34) == 67 {
        break f
      }
    }
  })
}

///|
pub fn Link::verify(
  l : Link,
  req : Exchange,
  f : Bytes,
  nak~ : Bool = false,
  grant? : Exchange,
) -> Bytes raise {
  assert_eq(@lab.u16(f, 36), 68)
  let end = 34 + @lab.u16(f, 38)
  guard end >= 282 && end <= f.length() else {
    fail("invalid DHCP datagram size")
  }
  let r = f[42:end].to_owned()
  let flood = req.flood || nak
  let dst = if flood { all } else { client(req.n) }
  let target = if flood {
    b"\xff\xff\xff\xff"
  } else {
    req.ci.unwrap_or(r[16:20].to_owned())
  }
  assert_true(
    f[:6] == dst[:] &&
    f[6:12] == l.gateway[:] &&
    f[26:30] == l.scope.server[:] &&
    f[30:34] == target[:],
  )
  let original = grant.map(g => (g.seconds.unwrap_or(l.scope.duration), g.sent))
  l.verify_dhcp(
    r,
    client(req.n),
    req.xid,
    req.kind,
    if req.ci is Some(_) {
      req.ci
    } else {
      req.wanted
    },
    req.id,
    req.id.is_empty(),
    req.ci is Some(_),
    nak,
    original,
    req.seconds,
    req.sent,
    router=req.router,
  )
}
