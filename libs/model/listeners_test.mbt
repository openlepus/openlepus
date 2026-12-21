///|
test "listener snapshots preserve wildcard and mapped addresses" {
  let tcp : @model.ListeningSocket = {
    protocol: "tcp",
    address: "0.0.0.0",
    port: 443,
  }
  let udp6 : @model.ListeningSocket = {
    protocol: "udp6",
    address: "::ffff:192.0.2.9",
    port: 65535,
  }
  let snapshot : @model.SocketSnapshot = {
    sockets: [tcp, udp6],
    ipv6_available: true,
  }
  assert_eq(@model.SocketSnapshot::decode(snapshot.encode()), snapshot)
  for address in ["::", "::1", "2001:db8::", "2001:db8:1:2:3:4:5:6"] {
    let sample = { ..snapshot, sockets: [{ ..udp6, address, }], }
    assert_eq(@model.SocketSnapshot::decode(sample.encode()), sample)
  }
  let empty : @model.SocketSnapshot = { sockets: [], ipv6_available: false, }
  assert_eq(@model.SocketSnapshot::decode(empty.encode()), empty)
  let full = { ..snapshot, sockets: Array::make(@model.LISTENER_LIMIT, udp6), }
  assert_true(full.encode().length() < 1048576)
  for
    bad in [
      { ..snapshot, ipv6_available: false, },
      { ..snapshot, sockets: [{ ..tcp, port: 0, }], },
      { ..snapshot, sockets: [{ ..tcp, port: 65536, }], },
      { ..snapshot, sockets: [{ ..tcp, protocol: "icmp", }], },
      { ..snapshot, sockets: [{ ..tcp, address: "127.0.0.256", }], },
      { ..snapshot, sockets: [{ ..udp6, address: "::1\n", }], },
      { ..snapshot, sockets: [{ ..udp6, address: "1::2::3", }], },
      { ..snapshot, sockets: [{ ..udp6, address: "::ffff:192.0.2.300", }], },
      { ..snapshot, sockets: Array::make(@model.LISTENER_LIMIT + 1, tcp), },
    ] {
    try @model.SocketSnapshot::decode(@json.to_json(bad).stringify()) catch {
      _ => continue
    } noraise {
      _ => fail("invalid socket snapshot accepted")
    }
  }
}
