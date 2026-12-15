///|
async test "upstream reflects only exact requests from the expected WAN address" {
  @async.with_timeout(2000, () => {
    let server = @socket.UdpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer server.close()
    let client = @socket.UdpClient(server.local_addr())
    defer client.close()
    let wan = client.local_addr().ip
    client.send(b"12345678")
    forwarding_reply(server, @socket.IpAddr("192.0.2.2"))
    for invalid in [b"1234567", b"1234567890"] {
      client.send(invalid)
      forwarding_reply(server, wan)
    }
    client.send(b"abcdefgh")
    forwarding_reply(server, wan)
    assert_eq(client.recv(), b"abcdefgh")
  })
}

///|
async test "stale, oversized and wrong-port replies cannot complete a forwarding probe" {
  @async.with_timeout(2000, () => {
    let bind = @socket.Addr::parse("127.0.0.1:0")
    let server = @socket.UdpServer(bind)
    defer server.close()
    let other = @socket.UdpServer(bind)
    defer other.close()
    let client = @socket.UdpClient(server.local_addr())
    defer client.close()
    let addr = client.local_addr()
    other.send(2UL.to_be_bytes(), addr)
    server.send(1UL.to_be_bytes(), addr)
    server.send(b"\x00\x00\x00\x00\x00\x00\x00\x02\x00", addr)
    assert_true(
      @async.with_timeout_opt(50, () => forwarding_exchange(client, 2UL))
      is None,
    )
    // Resume service on the same socket, including any delayed request.
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => {
        for ;; {
          forwarding_reply(server, addr.ip)
        }
      })
      forwarding_exchange(client, 3UL)
    })
  })
}
