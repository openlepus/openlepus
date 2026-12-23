///|
/// The upstream runs only on the emulated WAN stream. No host interface
/// participates in DHCP, address resolution or the gateway probe.
struct Peer {
  mut acks : Int32
  mut echoes : Int32
}

///|
let server = b"\xc0\x00\x02\x02"

///|
let mac = b"\x52\x54\x00\x22\x11\x01"

///|
let broadcast = b"\xff\xff\xff\xff"

///|
fn reply(dst : Bytes, ip : Bytes, protocol : Byte, data : Bytes) -> Bytes {
  let head = @lab.join_bytes([
    b"\x45\x00",
    @lab.word(data.length() + 20),
    Bytes::make(4, 0),
    Bytes::from_array([64, protocol]),
  ])
  @lab.join_bytes([
    dst,
    mac,
    b"\x08\x00",
    head,
    @lab.checksum(@lab.join_bytes([head, server, ip])),
    server,
    ip,
    data,
  ])
}

///|
fn Peer::answer(self : Peer, f : Bytes) -> Bytes? raise {
  guard f.length() >= 42 else { return None }
  let dst = f[6:12].to_owned()
  if @lab.u16(f, 12) == 0x806 && @lab.u16(f, 20) == 1 && f[38:42] == server[:] {
    return Some(
      @lab.join_bytes([
        dst,
        mac,
        b"\x08\x06\x00\x01\x08\x00\x06\x04\x00\x02",
        mac,
        server,
        f[22:32].to_owned(),
      ]),
    )
  }
  guard @lab.u16(f, 12) == 0x800 && (@lab.u16(f, 20) & 0x3fff) == 0 else {
    return None
  }
  let start = 14 + (f[14].to_int() & 15) * 4
  let end = 14 + @lab.u16(f, 16)
  guard start >= 34 && end <= f.length() && start + 8 <= end else {
    return None
  }
  if f[23] == 1 && f[start] == 8 && f[30:34] == server[:] {
    if f[start + 8:end] == b"OpenLepus-Gateway"[:] {
      self.echoes += 1
    }
    let body = f[start + 4:end].to_owned()
    return Some(
      reply(
        dst,
        f[26:30].to_owned(),
        1,
        @lab.join_bytes([b"\x00\x00", @lab.checksum(body), body]),
      ),
    )
  }
  guard f[23] == 17 &&
    @lab.u16(f, start) == 68 &&
    @lab.u16(f, start + 2) == 67 &&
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
  if kind == 3 {
    self.acks += 1
  }
  let payload = @lab.join_bytes([
    b"\x02",
    msg[1:12].to_owned(),
    Bytes::make(4, 0),
    b"\xc0\x00\x02\x28",
    server,
    Bytes::make(4, 0),
    msg[28:236].to_owned(),
    b"\x63\x82\x53\x63\x35\x01",
    if kind == 1 {
      b"\x02"
    } else {
      b"\x05"
    },
    b"\x36\x04",
    server,
    b"\x01\x04\xff\xff\xff\x00\x03\x04",
    server,
    b"\x06\x04\xc0\x00\x02\x03\x33\x04\x00\x00\x00\x3c\x3a\x04\x00\x00\x00\x14\x3b\x04\x00\x00\x00\x32",
    id,
    b"\xff",
  ])
  Some(
    reply(
      Bytes::make(6, 255),
      broadcast,
      17,
      @lab.join_bytes([
        b"\x00\x43\x00\x44",
        @lab.word(payload.length() + 8),
        b"\x00\x00",
        payload,
      ]),
    ),
  )
}

///|
async fn Board::upstream(self : Board) -> Peer {
  let peer : Peer = { acks: 0, echoes: 0, }
  let socket = @socket.Tcp::connect(
    @socket.Addr::parse("127.0.0.1:" + self.wan),
  )
  self.group.spawn_bg(no_wait=true, () => {
    defer socket.close()
    while socket.peek() is Some(_) {
      let size = socket.read_exactly(4)
      assert_eq(@lab.u16(size, 0), 0)
      if peer.answer(socket.read_exactly(@lab.u16(size, 2))) is Some(frame) {
        socket.write(
          @lab.join_bytes([b"\x00\x00", @lab.word(frame.length()), frame]),
        )
      }
    }
  })
  peer
}
