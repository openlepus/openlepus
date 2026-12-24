///|
/// Compute the pseudo-header checksum independently from the guest.
fn checksum(
  source : Bytes,
  dest : Bytes,
  proto : Int32,
  payload : Bytes,
) -> Bytes {
  @lab.checksum(
    @lab.join_bytes([
      source,
      dest,
      @lab.word(proto),
      @lab.word(payload.length()),
      payload,
    ]),
  )
}

///|
fn ipv4(
  source : Bytes,
  dest : Bytes,
  mac : Bytes,
  proto : Int32,
  payload : Bytes,
  damage~ : String = "",
) -> Bytes {
  let data = payload.to_fixedarray()
  let sum = checksum(source, dest, proto, payload)
  let at = if proto == 6 { 16 } else { 6 }
  data.blit_from_bytesview(
    at,
    if sum == b"\x00\x00" {
      b"\xff\xff"
    } else {
      sum
    },
  )
  let header = (b"\x45\x00" +
  @lab.word(20 + payload.length()) +
  Bytes::make(4, 0) +
  b"\x40" +
  Bytes::from_array([proto.to_byte()]) +
  b"\x00\x00" +
  source +
  dest).to_fixedarray()
  match damage {
    "checksum" => data[6] = data[6] ^ 1
    "fragment" => header[6] = 32
    "length" => data[5] = data[5] - 1
    "target" | "source" | "none" => {
      data[6] = 0
      data[7] = 0
      if damage == "target" {
        header[19] = 2
      }
      if damage == "source" {
        header[12] = 198
      }
    }
    _ => ()
  }
  header.blit_from_bytesview(10, @lab.checksum(Bytes::from_array(header)))
  @lab.join_bytes([
    device,
    mac,
    b"\x08\x00",
    Bytes::from_array(header),
    Bytes::from_array(data),
  ])
}

///|
async fn dns(
  exchange : async (Int32, Bytes) -> Bytes,
  server : Bytes,
  id : Int32,
  address : Int32,
  isolated~ : Bool = false,
  label~ : String = "OpenLepus",
) -> Unit {
  let src = ip(server, address)
  async fn ask(query : Bytes, damage : String) -> Bytes {
    let payload = b"\xc0\x01\x00\x35" +
      @lab.word(query.length() + 8) +
      b"\x00\x00" +
      query
    let reply = exchange(
      id,
      ipv4(src, server, client(id), 17, payload, damage~),
    )
    if reply.is_empty() {
      return reply
    }
    guard reply.length() >= 42 else { fail("short DNS response") }
    assert_eq(reply[:14].to_owned(), client(id) + device + b"\x08\x00")
    let n = @lab.u16(reply, 16)
    guard n >= 28 && 14 + n <= reply.length() else { fail("invalid IP length") }
    let packet = reply[14:14 + n].to_owned()
    assert_eq(@lab.checksum(packet[:20].to_owned()), b"\x00\x00")
    assert_eq(packet[12:24].to_owned(), server + src + b"\x00\x35\xc0\x01")
    assert_eq(@lab.u16(packet, 24), n - 20)
    assert_not_eq(@lab.u16(packet, 26), 0)
    assert_eq(checksum(server, src, 17, packet[20:].to_owned()), b"\x00\x00")
    packet[28:].to_owned()
  }
  let a = @network.question(0x1357, label + ".test")
  if isolated {
    assert_eq(ask(a, ""), b"")
    return
  }
  for
    (query, flags, count) in [
      (a, 0x8500, 1),
      (
        @network.question(0x1357, label.to_lower() + ".test", kind=28),
        0x8500,
        0,
      ),
      (@network.question(0x1357, "missing.test"), 0x8503, 0),
      (@network.question(0x1357, "outside.example"), 0x8105, 0),
    ] {
    let header = query.to_fixedarray()
    header.blit_from_bytesview(2, @lab.word(flags))
    header.blit_from_bytesview(6, @lab.word(count))
    let answer = if count == 1 {
      b"\xc0\x0c\x00\x01\x00\x01\x00\x00\x00\x1e\x00\x04" + server
    } else {
      b""
    }
    assert_eq(ask(query, ""), Bytes::from_array(header) + answer)
  }
  let bad = a.to_fixedarray()
  bad[5] = 2
  assert_eq(
    ask(Bytes::from_array(bad), ""),
    b"\x13\x57\x81\x01" + Bytes::make(8, 0),
  )
  for damage in ["checksum", "fragment", "length", "target", "source"] {
    assert_eq(ask(a, damage), b"", msg=damage)
  }
  assert_false(ask(a, "none").is_empty())
}
