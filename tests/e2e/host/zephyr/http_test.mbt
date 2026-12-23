///|
fn dword(n : Int32) -> Bytes {
  @lab.word(n >> 16) + @lab.word(n)
}

///|
fn read32(data : Bytes, at : Int32) -> Int32 {
  (@lab.u16(data, at) << 16) + @lab.u16(data, at + 2)
}

///|
let browser_mac = b"\x02\x00\x00\x00\x09\x01"

///|
/// The in-band path is a raw Ethernet peer, separate from the QEMU
/// management forward. Check partial segments, overlap and chunk framing.
async fn Switch::in_band(
  self : Switch,
  server : Bytes,
  name : String,
  path~ : String = "/switch",
  allowed~ : Bool = true,
  slot~ : Int32 = 0,
  ingress~ : Int32 = 0,
  trunk~ : Bool = false,
) -> Bytes {
  let port = self.port_seq
  self.port_seq += 1
  let mut seq = 1234
  let mut ack = 0
  async fn send(flags : Int32, ms : Int32, text : String) -> Array[Bytes] {
    let body = @utf8.encode(text)
    let tcp = @lab.join_bytes([
      @lab.word(port),
      @lab.word(80),
      dword(seq),
      dword(ack),
      Bytes::from_array([if flags == 2 { 0x60 } else { 0x50 }, flags.to_byte()]),
      b"\x12\x00",
      Bytes::make(4, 0),
      if flags == 2 {
        b"\x02\x04\x05\xb4"
      } else {
        b""
      },
      body,
    ])
    let frame = ipv4(ip(server, 50), server, browser_mac, 6, tcp)
    self.link(ingress, frame, trunk~, wait=ms)
  }
  let syn = send(2, 300, "")
  if !allowed {
    assert_eq(syn, [])
    return b""
  }
  guard syn is [answer, ..] && answer.length() >= 54 else {
    fail("missing SYN-ACK: " + name)
  }
  assert_eq(answer[:12].to_owned(), browser_mac + device)
  assert_eq(answer[29], server[3])
  assert_eq(answer[47] & 18, 18)
  ack = read32(answer, 38) + 1
  seq += 1
  ignore(send(16, 30, ""))
  let request = "GET " +
    path +
    " HTTP/1.1\r\nHost: " +
    name +
    "\r\nX-OpenLepus: switch\r\nConnection: close\r\n\r\n"
  let mut replies = send(24, 120, request)
  seq += request.length()
  let parts = []
  for _ in 0..<100 {
    let mut done = false
    for p in replies {
      if p.length() < 54 || @lab.u16(p, 36) != port {
        continue
      }
      let skip = ack - read32(p, 38)
      let start = 34 + (p[46].to_int() >> 4) * 4
      let end = 14 + @lab.u16(p, 16)
      if skip < 0 || skip > end - start {
        continue
      }
      guard end <= p.length() else { fail("truncated TCP data") }
      let part = p[start + skip:end].to_owned()
      parts.push(part)
      ack += part.length() + (p[47] & 1).to_int()
      if (p[47] & 1) != 0 {
        done = true
      }
    }
    if done {
      break
    }
    replies = send(16, 35, "")
  }
  ignore(send(17, 50, ""))
  let result = @lab.join_bytes(parts)
  let body = payload(result, 200)
  if path == "/switch" {
    assert_eq(body.length(), 5860)
    assert_eq(body[983 + 1224 * slot], server[3])
  }
  body
}

///|
async fn Switch::link(
  self : Switch,
  slot : Int32,
  frame : Bytes,
  trunk~ : Bool = false,
  wait~ : Int32 = 100,
) -> Array[Bytes] {
  let port = if trunk { 5 } else { slot + 1 }
  let vid = slot * 10
  let packets = self.exchange(
    port,
    if trunk {
      tag(frame, vid)
    } else {
      frame
    },
    wait~,
  )
  if slot == 0 &&
    @env.get_env_var("OPENLEPUS_SWITCH_MODE") != Some("--vlans-only") {
    return packets[0]
  }
  for index, data in packets {
    if index + 1 == port {
      continue
    }
    if slot > 0 &&
      frame[0] == 255 &&
      index + 1 == (if trunk { slot + 1 } else { 5 }) {
      assert_eq(data, [if trunk { frame } else { tag(frame, vid) }])
    } else {
      assert_eq(
        data,
        [],
        msg="unexpected traffic on port " + (index + 1).to_string(),
      )
    }
  }
  if !trunk {
    return packets[port - 1]
  }
  packets[4].map(p => {
    assert_true(p.length() >= 16)
    assert_eq(p[12:16].to_owned(), b"\x81\x00" + @lab.word(vid))
    p[:12].to_owned() + p[16:].to_owned()
  })
}

///|
async fn Switch::state(
  self : Switch,
  body? : Bytes,
  status~ : Int32 = 200,
  header~ : Bool = true,
) -> Bytes {
  @async.with_timeout(5000, () => {
    let addr = "127.0.0.1:" + self.port
    let socket = @socket.Tcp::connect(@socket.Addr::parse(addr))
    defer socket.close()
    let op = if body is Some(_) { "POST" } else { "GET" }
    let fields = if header { "X-OpenLepus: switch\r\n" } else { "" }
    let data = body.unwrap_or(b"")
    let size = if data.is_empty() {
      ""
    } else {
      "Content-Length: " + data.length().to_string() + "\r\n"
    }
    socket.write(
      @utf8.encode(
        op +
        " /switch HTTP/1.1\r\nHost: " +
        addr +
        "\r\n" +
        fields +
        size +
        "Connection: close\r\n\r\n",
      ) +
      data,
    )
    payload(socket.read_all(), status)
  })
}

///|
fn change(snapshot : Bytes, slot : Int32) -> FixedArray[Byte] {
  let base = 964 + slot * 1224
  let data : FixedArray[Byte] = FixedArray::make(28, 0)
  data.blit_from_bytesview(0, snapshot[:4])
  data[4] = (slot + 6).to_byte()
  data.blit_from_bytesview(5, snapshot[base:base + 19])
  data.blit_from_bytesview(24, snapshot[base + 20:base + 23])
  data
}

///|
async fn Switch::post(
  self : Switch,
  revision : Bytes,
  port : Int32,
  flags : Int32,
  vid~ : Int32 = 0,
  tags~ : Array[Int32] = [],
  status~ : Int32 = 200,
) -> Bytes {
  let body : FixedArray[Byte] = FixedArray::make(24, 0)
  body.blit_from_bytesview(0, revision[:4])
  body[4] = port.to_byte()
  body[5] = flags.to_byte()
  body.blit_from_bytesview(6, @lab.word(vid))
  for i, v in tags {
    body.blit_from_bytesview(8 + i * 2, @lab.word(v))
  }
  self.state(body=Bytes::from_array(body), status~)
}

///|
async fn Switch::save(
  self : Switch,
  port : Int32,
  flags : Int32,
  vid : Int32,
  tags~ : Array[Int32] = [],
) -> Bytes {
  let trial = self.post(self.state(), port, flags, vid~, tags~)
  assert_true(@lab.u16(trial, 24) > 0)
  self.post(trial, 0, 1)
}

///|
async fn Switch::ui(
  self : Switch,
  scenario : String,
  run : async (String) -> String,
) -> Unit {
  @lab.run_browser(
    self.group,
    [
      "run",
      "zephyr",
      "--target",
      "js",
      "--deny-warn",
      "--",
      scenario,
      "http://127.0.0.1:" + self.port,
    ],
    Map([]),
    (path, cmd) => {
      assert_eq(path, "/switch")
      run(cmd)
    },
  )
}

///|
fn payload(result : Bytes, status : Int32) -> Bytes raise {
  guard result.find(b"\r\n\r\n") is Some(split) else {
    fail("missing HTTP headers")
  }
  let head = @utf8.decode(result[:split]).to_lower()
  assert_true(
    head.has_prefix("http/1.1 " + status.to_string()) ||
    head.has_prefix("http/1.0 " + status.to_string()),
    msg=head,
  )
  if status != 200 {
    return result[split + 4:].to_owned()
  }
  let mut body = result[split + 4:].to_owned()
  if head.contains("transfer-encoding: chunked") {
    let chunks = []
    for ;; {
      guard body.find(b"\r\n") is Some(i) else { fail("missing chunk header") }
      let n = @string.parse_int(@utf8.decode(body[:i]), radix=16)
      if n == 0 {
        break
      }
      guard n > 0 && n <= body.length() - i - 4 else { fail("bad HTTP chunk") }
      chunks.push(body[i + 2:i + 2 + n].to_owned())
      body = body[i + 4 + n:].to_owned()
    }
    body = @lab.join_bytes(chunks)
  } else {
    guard head.split_once("content-length:") is Some((_, length)) else {
      fail("missing HTTP length")
    }
    assert_eq(
      body.length(),
      @string.parse_int(length.split("\r\n").to_array()[0].trim()),
    )
  }
  body
}
