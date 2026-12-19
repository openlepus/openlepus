///|
async test "connected UDP ignores unrelated replies and accepts the resolver" {
  @async.with_timeout(3000, () => {
    let server = @socket.UdpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer server.close()
    let other = @socket.UdpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer other.close()
    @async.with_task_group(group => {
      let task = group.spawn(() => {
        @dnslookup.lookup(server.local_addr().to_string(), "example.com")
      })
      let (question, peer) = server.recv()
      let reply = question[:2].to_owned() +
        b"\x81\x80" +
        question[4:].to_owned()
      other.send(reply, peer)
      server.send(
        Bytes::from_array([reply[0] ^ 1]) + reply[1:].to_owned(),
        peer,
      )
      server.send(reply, peer)
      assert_true(task.wait() is Answer(rcode=0, records=[]))
    })
  })
}

///|
async test "truncated UDP retries once over TCP" {
  @async.with_timeout(3000, () => {
    let tcp = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer tcp.close()
    let udp = @socket.UdpServer(tcp.local_addr())
    defer udp.close()
    @async.with_task_group(group => {
      let task = group.spawn(() => {
        @dnslookup.lookup(tcp.local_addr().to_string(), "example.com")
      })
      let (question, peer) = udp.recv()
      udp.send(
        question[:2].to_owned() + b"\x83\x80" + question[4:].to_owned(),
        peer,
      )
      let stream = tcp.accept()
      defer stream.close()
      let header = stream.read_exactly(2)
      let length = (header[0].to_int() << 8) | header[1].to_int()
      let request = stream.read_exactly(length)
      assert_eq(request, question)
      let response = request[:2].to_owned() +
        b"\x81\x83" +
        request[4:].to_owned()
      stream.write(
        Bytes::from_array([
          (response.length() >> 8).to_byte(),
          response.length().to_byte(),
        ]) +
        response,
      )
      assert_true(task.wait() is Answer(rcode=3, records=[]))
    })
  })
}

///|
async test "silent resolver times out without a fabricated response" {
  @async.with_timeout(5000, () => {
    let server = @socket.UdpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer server.close()
    @async.with_task_group(group => {
      let task = group.spawn(() => {
        @dnslookup.lookup(server.local_addr().to_string(), "example.com")
      })
      let (_, _) = server.recv()
      assert_true(task.wait() is Timeout)
    })
  })
}

///|
async test "invalid resolver and invalid name are errors" {
  for
    (resolver, name) in [
      ("0.0.0.0:53", "example.com"),
      ("127.0.0.1:53", "invalid..name"),
    ] {
    let failed = try {
      @dnslookup.lookup(resolver, name) |> ignore
      false
    } catch {
      _ => true
    }
    assert_true(failed)
  }
}
