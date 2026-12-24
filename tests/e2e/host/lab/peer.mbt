///|
/// The upstream runs only on the emulated WAN stream. No host interface
/// participates in DHCP, address resolution or the gateway probe.
pub struct Peer {
  mut requests : Int32
  mut replies : Int32
  mut enabled : Bool
  mut acks : Int32
  mut echoes : Int32
  mut queries : Int32
  unicast : Bool
  rebind : Bool
  silent_first : Bool
  mut first : Bytes?
  mut next : Bytes?
  mut unanswered : Int32
  mut renewal : Bytes?
  mut renewals : Int32
  mut rebindings : Int32
  mut replacements : Int32
}

///|
let server = b"\xc0\x00\x02\x02"

///|
let replacement = b"\xc0\x00\x02\x09"

///|
let lease = b"\xc0\x00\x02\x28"

///|
let mac = b"\x52\x54\x00\x22\x11\x01"

///|
let broadcast = b"\xff\xff\xff\xff"

///|
fn reply(
  dst : Bytes,
  ip : Bytes,
  protocol : Byte,
  data : Bytes,
  source~ : Bytes = server,
) -> Bytes {
  let head = join_bytes([
    b"\x45\x00",
    word(data.length() + 20),
    Bytes::make(4, 0),
    Bytes::from_array([64, protocol]),
  ])
  join_bytes([
    dst,
    mac,
    b"\x08\x00",
    head,
    checksum(join_bytes([head, source, ip])),
    source,
    ip,
    data,
  ])
}

///|
fn Peer::answer(self : Peer, f : Bytes) -> Bytes? raise {
  guard f.length() >= 42 else { return None }
  let dst = f[6:12].to_owned()
  if u16(f, 12) == 0x806 &&
    u16(f, 20) == 1 &&
    (f[38:42] == server[:] || (self.rebind && f[38:42] == replacement[:])) {
    return Some(
      join_bytes([
        dst,
        mac,
        b"\x08\x06\x00\x01\x08\x00\x06\x04\x00\x02",
        mac,
        f[38:42].to_owned(),
        f[22:32].to_owned(),
      ]),
    )
  }
  guard u16(f, 12) == 0x800 && (u16(f, 20) & 0x3fff) == 0 else { return None }
  let start = 14 + (f[14].to_int() & 15) * 4
  let end = 14 + u16(f, 16)
  guard start >= 34 && end <= f.length() && start + 8 <= end else {
    return None
  }
  if f[23] == 1 && f[start] == 8 && f[30:34] == server[:] {
    if f[start + 8:end] == b"OpenLepus"[:] {
      self.requests += 1
      if !self.enabled {
        return None
      }
      self.replies += 1
    }
    if f[start + 8:end] == b"OpenLepus-Gateway"[:] {
      if !self.enabled {
        return None
      }
      self.echoes += 1
    }
    let body = f[start + 4:end].to_owned()
    return Some(
      reply(
        dst,
        f[26:30].to_owned(),
        1,
        join_bytes([b"\x00\x00", checksum(body), body]),
      ),
    )
  }
  // Independent lab.test resolver.
  if f[23] == 17 && u16(f, start + 2) == 53 && f[30:34] == server[:] {
    let q = f[start + 8:end]
    let name = b"\x03lab\x04test\x00"
    guard q.length() >= 26 && q[12:22] == name[:] else { return None }
    let addr = match u16(f, start + 30) {
      1 => b"\xc0\x00\x02\x4d"
      28 => b"\x20\x01\x0d\xb8\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x77"
      _ => return None
    }
    self.queries += 1
    let data = join_bytes([
      q[:2].to_owned(),
      b"\x81\x80\x00\x01\x00\x01\x00\x00\x00\x00",
      q[12:26].to_owned(),
      b"\xc0\x0c",
      q[22:26].to_owned(),
      Bytes::make(4, 0),
      word(addr.length()),
      addr,
    ])
    return Some(
      reply(
        dst,
        f[26:30].to_owned(),
        17,
        join_bytes([
          b"\x00\x35",
          f[start:start + 2].to_owned(),
          word(data.length() + 8),
          b"\x00\x00",
          data,
        ]),
      ),
    )
  }
  guard f[23] == 17 &&
    u16(f, start) == 68 &&
    u16(f, start + 2) == 67 &&
    start + 248 <= end else {
    return None
  }
  let msg = f[start + 8:end]
  let mut kind : Byte = 0
  let mut id = b""
  let mut selecting = false
  let mut i = 240
  while i < msg.length() {
    let code = msg[i]
    i += 1
    if code == 255 {
      break
    }
    if code == 0 {
      continue
    }
    guard i < msg.length() else { fail("short DHCP option") }
    let n = msg[i].to_int()
    i += 1
    guard i + n <= msg.length() else { fail("truncated DHCP option") }
    if code == 53 && n == 1 {
      kind = msg[i]
    }
    if code == 54 {
      selecting = true
    }
    if code == 61 {
      id = msg[i - 2:i + n].to_owned()
    }
    i += n
  }
  guard kind == 1 || kind == 3 else { return None }
  if kind == 1 || selecting {
    assert_true(
      msg[12:16] == Bytes::make(4, 0)[:] &&
      f[26:30] == Bytes::make(4, 0)[:] &&
      f[30:34] == broadcast[:],
    )
  }
  // A T2 ACK can identify a different renewal server.
  let mut source = server
  let mut identifier = server
  if self.silent_first {
    let xid = msg[4:8].to_owned()
    if kind == 1 && self.first is None {
      self.first = Some(xid)
    }
    if self.first == Some(xid) {
      if kind == 3 {
        assert_eq(dhcp_options(msg.to_owned())[54], replacement)
        self.unanswered += 1
        return None
      }
      source = replacement
      identifier = replacement
    } else if kind == 1 {
      self.next = Some(xid)
    } else if selecting {
      assert_eq(self.next, Some(xid))
      assert_eq(dhcp_options(msg.to_owned())[54], server)
    }
  }
  if self.rebind && kind == 3 && msg[12:16] != Bytes::make(4, 0)[:] {
    let opts = dhcp_options(msg.to_owned())
    assert_true(msg[12:16] == lease[:] && f[26:30] == lease[:])
    assert_eq(opts[61], join_bytes([b"\x01", dst]))
    assert_false(opts.contains(50) || opts.contains(54))
    let xid = msg[4:8].to_owned()
    if f[30:34] == broadcast[:] {
      assert_true(self.renewals > 0 && self.rebindings == 0)
      assert_eq(self.renewal, Some(xid))
      identifier = replacement
      self.rebindings += 1
    } else if self.rebindings > 0 {
      assert_true(f[30:34] == replacement[:])
      assert_not_eq(self.renewal, Some(xid))
      self.replacements += 1
      source = replacement
      identifier = replacement
    } else {
      assert_true(f[30:34] == server[:])
      if self.renewal is None {
        self.renewal = Some(xid)
      }
      self.renewals += 1
      return None
    }
  }
  if kind == 3 {
    self.acks += 1
  }
  let payload = join_bytes([
    b"\x02",
    msg[1:12].to_owned(),
    Bytes::make(4, 0),
    lease,
    source,
    Bytes::make(4, 0),
    msg[28:236].to_owned(),
    b"\x63\x82\x53\x63\x35\x01",
    if kind == 1 {
      b"\x02"
    } else {
      b"\x05"
    },
    b"\x36\x04",
    identifier,
    b"\x01\x04\xff\xff\xff\x00\x03\x04",
    server,
    if self.rebind {
      b"\x06\x04\xc0\x00\x02\x03\x33\x04\x00\x00\x00\x0c\x3a\x04\x00\x00\x00\x01\x3b\x04\x00\x00\x00\x03"
    } else {
      b"\x06\x04\xc0\x00\x02\x03\x33\x04\x00\x00\x00\x3c\x3a\x04\x00\x00\x00\x14\x3b\x04\x00\x00\x00\x32"
    },
    id,
    b"\xff",
  ])
  Some(
    reply(
      if self.unicast {
        dst
      } else {
        Bytes::make(6, 255)
      },
      if self.unicast {
        lease
      } else {
        broadcast
      },
      17,
      source~,
      join_bytes([
        b"\x00\x43\x00\x44",
        word(payload.length() + 8),
        b"\x00\x00",
        payload,
      ]),
    ),
  )
}

///|
pub async fn upstream(group : @async.TaskGroup, port : String) -> Peer {
  upstream_connection(
    group,
    @socket.Tcp::connect(@socket.Addr::parse("127.0.0.1:" + port)),
  )
}

///|
pub fn upstream_connection(
  group : @async.TaskGroup,
  socket : @socket.Tcp,
  unicast~ : Bool = false,
  rebind~ : Bool = false,
  silent_first~ : Bool = false,
) -> Peer {
  let peer : Peer = {
    acks: 0,
    echoes: 0,
    queries: 0,
    unicast,
    rebind,
    silent_first,
    first: None,
    next: None,
    unanswered: 0,
    renewal: None,
    renewals: 0,
    rebindings: 0,
    replacements: 0,
    requests: 0,
    replies: 0,
    enabled: true,
  }
  group.spawn_bg(no_wait=true, () => {
    defer socket.close()
    while socket.peek() is Some(_) {
      let size = socket.read_exactly(4)
      assert_eq(u16(size, 0), 0)
      if peer.answer(socket.read_exactly(u16(size, 2))) is Some(frame) {
        socket.write(join_bytes([b"\x00\x00", word(frame.length()), frame]))
      }
    }
  })
  peer
}

///|
pub fn Peer::set_enabled(self : Peer, value : Bool) -> Unit {
  self.enabled = value
}
