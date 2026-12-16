///|
async test "WAN fixture stops with a pending accept or an incomplete request" {
  @async.with_timeout(5000, () => {
    let target = @socket.Addr::parse("127.0.0.1:0")
    for turn in 0..<12 {
      @async.with_task_group(group => {
        let address = serve_uplink(group, target)
        let (reply, body) = @http.get("http://\{address}/")
        assert_eq(reply.code, 200)
        assert_eq(body.binary(), b"source=127.0.0.1 destination=127.0.0.1\n")
        // Alternate between an idle accept, a newly connected peer and
        // a handler waiting for the rest of an HTTP header.
        if turn % 3 != 0 {
          let pending = @socket.Tcp::connect(address)
          group.add_defer(() => pending.close())
          if turn % 3 == 2 {
            pending.write(b"GET / HTTP/1.1\r\n")
            @async.pause()
          }
        }
      })
    }
  })
}
