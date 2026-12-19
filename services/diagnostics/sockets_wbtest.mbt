///|
test "parse listening TCP and bound UDP addresses" {
  assert_eq(
    parse_socket_line("  0: 0100007F:1F90 00000000:0000 0A 0", "tcp", false),
    Some({ protocol: "tcp", address: "127.0.0.1", port: 8080, }),
  )
  assert_eq(
    parse_socket_line(
      "  1: 00000000000000000000000001000000:0035 00000000000000000000000000000000:0000 07 0",
      "udp", true,
    ),
    Some({ protocol: "udp6", address: "::1", port: 53, }),
  )
  assert_eq(
    parse_socket_line("0: 0100007F:1F90 00000000:0000 01 0", "tcp", false),
    None,
  )
  assert_eq(
    parse_socket_line("0: 0100007F:1F90 00000000:0000 01 0", "udp", false),
    None,
  )
}

///|
test "reject malformed listening addresses" {
  ignore(
    @test.expect_error(() => {
      parse_socket_line("0: INVALID:0035 00000000:0000 0A 0", "tcp", false)
    }),
  )
  ignore(
    @test.expect_error(() => {
      parse_socket_line("0: 0100007F:0000 00000000:0000 0A 0", "tcp", false)
    }),
  )
}

///|
async test "read a bounded live socket snapshot" {
  let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer listener.close()
  let udp = @socket.UdpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer udp.close()
  let sockets = listening_sockets().sockets
  assert_true(
    sockets
    .iter()
    .any(s => {
      s.protocol == "tcp" &&
      s.address == "127.0.0.1" &&
      s.port == listener.local_addr().port.to_int()
    }),
  )
  assert_true(
    sockets
    .iter()
    .any(s => {
      s.protocol == "udp" &&
      s.address == "127.0.0.1" &&
      s.port == udp.local_addr().port.to_int()
    }),
  )
}

///|
async test "socket snapshots handle tables larger than a process status" {
  let listeners : Array[@socket.TcpServer] = []
  defer (for listener in listeners {
    listener.close()
  })
  for i = 0; i < 120; i = i + 1 {
    listeners.push(@socket.TcpServer(@socket.Addr::parse("127.0.0.1:0")))
  }
  let table = proc_text("/proc/net/tcp", limit=2097152)
  assert_true(table.length() > 16384)
  let sockets = listening_sockets().sockets
  for listener in listeners {
    assert_true(
      sockets
      .iter()
      .any(s => {
        s.protocol == "tcp" &&
        s.address == "127.0.0.1" &&
        s.port == listener.local_addr().port.to_int()
      }),
    )
  }
}
