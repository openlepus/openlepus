///|
test "Linux packet delivery mixes native interface order and network EtherType" {
  // Compared with the 20-byte Linux sockaddr_ll on x86-64 and arm64 musl.
  let mac = b"\x01\x02\x03\x04\x05\x06"
  let address = peer(0x01020304U, mac).unwrap()
  assert_eq(@hex.encode(address[:]), "1100080004030201000000060102030405060000")
  assert_eq(peer(0U, mac), None)
  assert_eq(peer(0x80000000U, mac), None)
  assert_eq(peer(1U, b"short"), None)
  assert_eq(peer(1U, mac + b"x"), None)
}

///|
test "IPv4 bind selects the interface without supplying a destination" {
  assert_eq(
    @hex.encode(ipv4_bind(0x01020304U).unwrap()[:]),
    "1100080004030201000000000000000000000000",
  )
  assert_eq(ipv4_bind(0U), None)
}
