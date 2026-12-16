///|
test "the LAN datagram preserves DHCP bytes and checksums the IPv4 header" {
  let server = 0x0a2a0001U
  let reply : @dhcp.Datagram = {
    mac: b"\x02\x00\x00\x00\x00\xab",
    address: 0x0a2a0064U,
    port: 68,
    payload: Bytes::makei(300, i => i.to_byte()),
  }
  let unicast = ipv4_reply(server, reply).unwrap()
  assert_eq(unicast.length(), 328)
  assert_eq(
    @hex.encode(unicast[:28]),
    "4500014800004000401124ed0a2a00010a2a00640043004401340000",
  )
  assert_eq(unicast[28:], reply.payload[:])
  let broadcast = ipv4_reply(server, {
    ..reply,
    mac: b"\xff\xff\xff\xff\xff\xff",
    address: 0xffffffffU,
    payload: Bytes::make(1472, 0x55),
  }).unwrap()
  assert_eq(broadcast.length(), 1500)
  assert_eq(
    @hex.encode(broadcast[:28]),
    "450005dc0000400040112ae70a2a0001ffffffff0043004405c80000",
  )
  assert_true(
    ipv4_reply(server, { ..reply, payload: Bytes::make(240, 0), }) is Some(_),
  )
  for
    invalid in [
      { ..reply, mac: b"", },
      { ..reply, port: 67, },
      { ..reply, payload: Bytes::make(239, 0), },
      { ..reply, payload: Bytes::make(1473, 0), },
    ] {
    assert_true(ipv4_reply(server, invalid) is None)
  }
}

///|
async test "the LAN lock excludes another writer until the owner closes" {
  let root = @fs.tmpdir(prefix="dhcp-lock")
  defer @fs.remove(root, recursive=true)
  let path = root + "/dhcp.lock"
  let owner = claim(path)
  replace(root + "/leases", "")
  assert_true(
    try {
      let other = claim(path)
      other.close()
      false
    } catch {
      Failure(message) => message.contains("LAN DHCP already owned")
      _ => false
    },
  )
  owner.close()
  let next = claim(path)
  next.close()
}
