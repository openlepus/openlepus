///|
fn query(id : Byte, name : Bytes) -> Bytes {
  b"\x33" +
  Bytes::from_array([id]) +
  b"\x01\x00\x00\x01\x00\x00\x00\x00\x00\x00" +
  name +
  b"\x00\x00\x01\x00\x01"
}

///|
let local_name = b"\x04only\x04test"

///|
let external_name = b"\x04only\x07example"

///|
test "only numeric unicast IPv4 resolver endpoints are eligible" {
  let listen = @socket.Addr::parse("127.0.0.1:53001")
  let target = @socket.Addr::parse("127.0.0.1:53002")
  assert_eq(resolver(target.to_string(), listen), target)
  for
    value in [
      "invalid.example:53002",
      "127.0.0.1",
      "127.0.0.1:0",
      "127.0.0.1:65536",
      "[::1]:53002",
      "0.0.0.0:53002",
      "224.0.0.1:53002",
      "255.255.255.255:53002",
      listen.to_string(),
    ] {
    try resolver(value, listen) catch {
      _ => ()
    } noraise {
      _ => fail("unexpected resolver")
    }
  }
}

///|
/// Select a high loopback port available on both transports.
async fn free_endpoint() -> @socket.Addr {
  for _ in 0..<10 {
    let udp = @socket.UdpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer udp.close()
    let address = udp.local_addr()
    guard address.port > 1023 else { continue }
    let tcp = @socket.TcpServer(address) catch {
      err if @async.is_being_cancelled() => raise err
      _ => continue
    }
    defer tcp.close()
    return address
  }
  fail("no dual-transport loopback port")
}

///|
async test "local-only DNS answers authoritatively and refuses recursion on UDP and TCP" {
  @async.with_timeout(3000, () => {
    let address = free_endpoint()
    let records = [
      @dns.Record::new("ready.openlepus.test", Txt(b"wireless")).unwrap(),
    ]
    let txt = b"\x33\x01\x01\x00\x00\x01\x00\x00\x00\x00\x00\x00" +
      b"\x05ready\x09openlepus\x04test\x00\x00\x10\x00\x01"
    serve(address, records, None, local_only=true, _ => {
      let udp = @socket.UdpClient(address)
      defer udp.close()
      let tcp = @socket.Tcp::connect(address)
      defer tcp.close()
      for
        (request, flags, count) in [
          (txt, b"\x85\x00", 1),
          (query(2, local_name), b"\x85\x03", 0),
          (query(3, external_name), b"\x81\x05", 0),
        ] {
        udp.send(request)
        let reply = udp.recv()
        tcp.write(frame(request))
        assert_eq(read_frame(tcp), reply)
        assert_eq(reply[:2], request[:2])
        assert_eq(reply[2:4], flags[:])
        assert_eq(reply[7].to_int(), count)
        assert_eq(reply[12:request.length()], request[12:])
        if count == 1 {
          assert_true(reply.has_suffix(b"\x08wireless"))
        }
      }
    })
  })
}

///|
async test "TCP preserves pipelined frames and missing WAN leases keep recursion available" {
  @async.with_timeout(4000, () => {
    let address = free_endpoint()
    let records = [@dns.Record::new("only.test", A(0xc0000201U)).unwrap()]
    serve(address, records, None, _ => {
      let client = @socket.Tcp::connect(address)
      defer client.close()
      let mut packets = b""
      for i in 0..<TCP_REQUESTS {
        packets = packets + frame(query(i.to_byte(), local_name))
      }
      client.write(packets[:1])
      @async.pause()
      client.write(packets[1:])
      for i in 0..<TCP_REQUESTS {
        let answer = read_frame(client)
        assert_eq(answer[1], i.to_byte())
        assert_eq(answer[7], 1)
        assert_true(answer.has_suffix(b"\xc0\x00\x02\x01"))
      }
      assert_eq(client.read(), None)
      let udp = @socket.UdpClient(address)
      defer udp.close()
      udp.send(query(0x44, external_name))
      let failed = udp.recv()
      assert_eq(failed[3], 0x82) // RA and SERVFAIL while awaiting a WAN lease
      udp.send(query(0x45, local_name))
      let answer = udp.recv()
      assert_eq(answer[3], 0x80)
      assert_eq(answer[7], 1)
    })
  })
}

///|
priv suberror StopFixture

///|
async test "a callback failure cancels incomplete reads and permits immediate rebinding" {
  @async.with_timeout(3000, () => {
    let upstream = @socket.UdpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer upstream.close()
    let address = free_endpoint()
    let mut pending : @socket.Tcp? = None
    defer (if pending is Some(client) { client.close() })
    try
      serve(address, [], Some(upstream.local_addr().to_string()), _ => {
        let stream = @socket.Tcp::connect(address)
        pending = Some(stream)
        stream.write(b"\x00")
        let udp = @socket.UdpClient(address)
        defer udp.close()
        udp.send(query(0x11, external_name))
        let (_, _) = upstream.recv()
        raise StopFixture
      })
    catch {
      StopFixture => ()
      err => raise err
    } noraise {
      _ => fail("callback error lost")
    }
    serve(address, [], None, _ => {
      let client = @socket.UdpClient(address)
      defer client.close()
      client.send(query(0x12, local_name))
      assert_eq(client.recv()[3] & 15, 3)
    })
  })
}

///|
async test "a connected upstream ignores a different source and mismatched IDs" {
  @async.with_timeout(3000, () => {
    let loopback = @socket.Addr::parse("127.0.0.1:0")
    let upstream = @socket.UdpServer(loopback)
    defer upstream.close()
    let other = @socket.UdpServer(loopback)
    defer other.close()
    let address = free_endpoint()
    serve(address, [], Some(upstream.local_addr().to_string()), _ => {
      let client = @socket.UdpClient(address)
      defer client.close()
      let question = query(0x22, external_name)
      client.send(question)
      let (packet, peer) = upstream.recv()
      assert_eq(packet[2:], question[2:])
      assert_true(peer.port > 1023 && peer.port != address.port)
      let valid = packet[:2].to_owned() + b"\x81\x80" + packet[4:].to_owned()
      let invalid = packet[:2].to_owned() + b"\x81\x85" + packet[4:].to_owned()
      other.send(invalid, peer)
      upstream.send(
        Bytes::from_array([invalid[0] ^ 1]) + invalid[1:].to_owned(),
        peer,
      )
      upstream.send(valid, peer)
      assert_eq(client.recv(), question[:2].to_owned() + valid[2:].to_owned())
    })
  })
}

///|
async test "stalled TCP frames expire without consuming the UDP budget" {
  @async.with_timeout(FRAME_MS + 3000, () => {
    let address = free_endpoint()
    serve(address, [], None, _ => {
      let idle : Array[@socket.Tcp] = []
      defer (for stream in idle {
        stream.close()
      })
      for i in 0..<TCP_CLIENTS {
        let stream = @socket.Tcp::connect(address)
        idle.push(stream)
        // Some peers stop before a complete length, others midway through
        // the body. Both consume the same single frame deadline.
        stream.write(if i % 2 == 0 { b"\x00" } else { b"\x00\x20\x01" })
      }
      let udp = @socket.UdpClient(address)
      defer udp.close()
      udp.send(query(0x77, local_name))
      assert_eq(udp.recv()[3] & 15, 3)
      for stream in idle {
        assert_eq(stream.read(), None)
      }
      let next = @socket.Tcp::connect(address)
      defer next.close()
      next.write(frame(query(0x78, local_name)))
      assert_eq(read_frame(next)[3] & 15, 3)
    })
  })
}
