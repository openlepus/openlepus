///|
// Convert network-order fixture words to the procfs layout on supported Linux
// x86-64 and little-endian ARM64 targets, independently of the parser.
fn proc_address(network : String) -> String {
  let out = StringBuilder()
  for i = 0; i < network.length(); i = i + 8 {
    out.write_view(network[i + 6:i + 8])
    out.write_view(network[i + 4:i + 6])
    out.write_view(network[i + 2:i + 4])
    out.write_view(network[i:i + 2])
  }
  out.to_string()
}

///|
test "listener addresses preserve inet_ntop formatting" {
  for
    (network, expected) in [
      ("00000000", "0.0.0.0"),
      ("7F000001", "127.0.0.1"),
      ("C0000201", "192.0.2.1"),
      ("FFFFFFFF", "255.255.255.255"),
      ("00000000000000000000000000000000", "::"),
      ("00000000000000000000000000000001", "::1"),
      ("0000000000000000000000000000FFFF", "::ffff"),
      ("00000000000000000000000000010000", "::0.1.0.0"),
      ("000000000000000000000000C0000201", "::192.0.2.1"),
      ("00000000000000000000FFFFC0000201", "::ffff:192.0.2.1"),
      ("00000000000000000000FFFF00000000", "::ffff:0.0.0.0"),
      ("20010DB8000000010002000300040005", "2001:db8:0:1:2:3:4:5"),
      ("20010DB8000000000001000000000002", "2001:db8::1:0:0:2"),
      ("00000000000100020000000000030004", "::1:2:0:0:3:4"),
      ("20010000000000010000000000000002", "2001:0:0:1::2"),
      ("20010DB8000100020000000000000000", "2001:db8:1:2::"),
      ("00010002000300040005000600070008", "1:2:3:4:5:6:7:8"),
      (
        "FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF", "ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff",
      ),
      ("20010DB8000000000000FFFFC0000201", "2001:db8::ffff:c000:201"),
    ] {
    let ipv6 = network.length() == 32
    let parsed = parse_socket_line(
      "0: \{proc_address(network)}:1F90 unused 0A 0",
      "tcp",
      ipv6,
    )
    assert_eq(
      parsed,
      Some({
        protocol: if ipv6 {
          "tcp6"
        } else {
          "tcp"
        },
        address: expected,
        port: 8080,
      }),
    )
  }
}

///|
test "listener address input keeps the native adapter acceptance boundary" {
  for
    (address, ipv6) in [
      ("", false),
      ("0100007", false),
      ("0100007FF", false),
      ("0100007f", false),
      ("+100007F", false),
      ("0x00007F", false),
      ("G100007F", false),
      ("０100007F", false),
      ("0000000000000000000000000100000", true),
      ("000000000000000000000000010000000", true),
      ("0000000000000000000000000100000a", true),
      ("0100007F", true),
      ("00000000000000000000000001000000", false),
      ("0100\u0000007F", false),
    ] {
    ignore(
      @test.expect_error(() => {
        parse_socket_line("0: \{address}:0035 unused 0A 0", "tcp", ipv6)
      }),
    )
  }
  // The previous adapter received a C string: bytes after NUL were ignored.
  assert_eq(
    parse_socket_line("0: 0100007F\u0000ignored:0035 unused 0A 0", "tcp", false),
    Some({ protocol: "tcp", address: "127.0.0.1", port: 53, }),
  )
}
