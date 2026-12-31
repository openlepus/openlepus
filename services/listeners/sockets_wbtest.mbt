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
  let port = udp.local_addr().port.to_int()
  let (inode, idle) = udp_backlog("127.0.0.1", port).unwrap()
  assert_eq(idle, 0U)
  let client = @socket.UdpClient(udp.local_addr())
  defer client.close()
  client.send(b"pending")
  let (current, queued) = udp_backlog("127.0.0.1", port).unwrap()
  assert_eq(current, inode)
  assert_true(queued > 0U)
  ignore(udp.recv())
  assert_eq(udp_backlog("127.0.0.1", port), Some((inode, 0U)))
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
async test "read live IPv6 loopback TCP and UDP bindings" {
  let listener = @socket.TcpServer(@socket.Addr::parse("[::1]:0"))
  defer listener.close()
  let udp = @socket.UdpServer(@socket.Addr::parse("[::1]:0"))
  defer udp.close()
  let snapshot = listening_sockets()
  assert_true(snapshot.ipv6_available)
  for
    (protocol, port) in [
      ("tcp6", listener.local_addr().port.to_int()),
      ("udp6", udp.local_addr().port.to_int()),
    ] {
    assert_true(
      snapshot.sockets
      .iter()
      .any(s => s.protocol == protocol && s.address == "::1" && s.port == port),
    )
  }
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
  let table = @processes.read_text("/proc/net/tcp", limit=2097152)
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

///|
async test "missing headers and incomplete tables cannot appear empty" {
  let header = "sl local_address rem_address st\n"
  let snapshot = read_socket_tables(_ => header)
  assert_true(snapshot.sockets.is_empty() && snapshot.ipv6_available)
  for invalid in ["", "wrong\n", header + "0: 0100007F:0050 00000000:0000 0A"] {
    try
      read_socket_tables(path => {
        if path == "/proc/net/udp6" {
          invalid
        } else {
          header
        }
      })
    catch {
      _ => continue
    } noraise {
      _ => fail("incomplete table was accepted")
    }
  }
}

///|
async test "IPv4-only kernels differ from one missing IPv6 table" {
  let root = @fs.tmpdir(prefix="socket-table")
  defer @fs.remove(root, recursive=true)
  let header = "sl local_address rem_address st\n"
  let table = read_socket_tables(path => {
    if path.has_suffix("6") {
      @fs.read_text(root + "/missing")
    } else {
      header
    }
  })
  assert_false(table.ipv6_available)
  assert_true(table.sockets.is_empty())
  try
    read_socket_tables(path => {
      if path == "/proc/net/tcp6" {
        @fs.read_text(root + "/missing")
      } else {
        header
      }
    })
  catch {
    _ => ()
  } noraise {
    _ => fail("a partial IPv6 observation cannot be presented as complete")
  }
}
