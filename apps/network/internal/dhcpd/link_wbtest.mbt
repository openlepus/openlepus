///|
test "Linux packet delivery mixes native interface order and network EtherType" {
  // Compared with the 20-byte Linux sockaddr_ll on x86-64 and arm64 musl.
  let mac = b"\x01\x02\x03\x04\x05\x06"
  let peer = ethernet_peer(0x01020304U, mac).unwrap()
  assert_eq(@hex.encode(peer[:]), "1100080004030201000000060102030405060000")
  assert_eq(ethernet_peer(0U, mac), None)
  assert_eq(ethernet_peer(0x80000000U, mac), None)
  assert_eq(ethernet_peer(1U, b"short"), None)
  assert_eq(ethernet_peer(1U, mac + b"x"), None)
}

///|
test "the ARP socket must report the selected Ethernet protocol and LAN index" {
  let peer = ethernet_peer(
    0x01020304U,
    b"\xff\xff\xff\xff\xff\xff",
    protocol=ETH_P_ARP,
  ).unwrap()
  assert_eq(@hex.encode(peer[:]), "110008060403020100000006ffffffffffff0000")
  let name = @hex.decode("1100080604030201010000065254000003010000").to_fixedarray()
  for size in [18U, 20U] {
    assert_eq(device_mac(name, size, peer), Some(b"\x52\x54\x00\x00\x03\x01"))
  }
  assert_eq(device_mac(name, 17U, peer), None)
  for i in [0, 2, 4, 8, 9, 11] {
    name[i] = name[i] ^ 1
    assert_eq(device_mac(name, 20U, peer), None)
    name[i] = name[i] ^ 1
  }
}

///|
async test "an unavailable LAN index is inconclusive" {
  let pool = test_pool()
  let now = seconds()
  let store = @dhcp.Store::new(Lan, 4).unwrap()
  let server = @dhcp.Engine::start(store, pool, now).unwrap()
  defer server.stop()
  let req = discover()
  // Index zero is rejected before opening any packet socket.
  guard server.begin(now, req) is Check(check) else { fail("missing check") }
  assert_true(observe(0U, check) is Inconclusive)
}

///|
async test "binding drain is bounded and leaves subsequent UDP messages intact" {
  let server = @socket.UdpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let peer = @socket.UdpClient(server.local_addr())
  defer peer.close()
  drain(server.fd())
  peer.send(b"before")
  peer.send(b"also before")
  assert_true(
    try {
      drain(server.fd(), budget=1)
      false
    } catch {
      Failure(reason) => reason.contains("cannot drain LAN socket")
      _ => false
    },
  )
  drain(server.fd())
  peer.send(b"after")
  let (data, source) = @async.with_timeout(1000, () => server.recv())
  assert_eq(data, b"after")
  assert_eq(source.port, peer.local_addr().port)
}
