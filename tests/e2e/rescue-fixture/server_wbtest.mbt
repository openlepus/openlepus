///|
fn sample(stall : Stall) -> Fixture {
  {
    stall,
    assets: { "/recovery.wasm": ("application/wasm", b"123456789") },
    events: None,
    requests: 0,
    retired: false,
    loads: 0,
    posts: 0,
    uploaded: 0,
    valid_upload: true,
  }
}

///|
async fn request(addr : @socket.Addr, line : String) -> @socket.Tcp {
  let client = @socket.Tcp::connect(addr)
  client.write(
    "\{line} HTTP/1.1\r\nHost: localhost\r\nContent-Length: 0\r\n\r\n",
  )
  client
}

///|
async test "a stalled module sends eight bytes and the retry sends the entire body" {
  let fixture = sample(Module)
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      server.run_forever((tcp, _) => fixture.serve(tcp))
    })
    @async.with_timeout(3000, () => {
      let first = request(server.addr, "GET /recovery.wasm")
      defer first.close()
      let header = first.read_until("\r\n\r\n").unwrap()
      assert_true(header.contains("Content-Length: 9"))
      assert_eq(first.read_exactly(8), b"12345678")
      assert_true(@async.with_timeout_opt(50, () => first.read_some()) is None)
      let retry = request(server.addr, "GET /recovery.wasm")
      defer retry.close()
      assert_eq(retry.read_until("\r\n\r\n"), Some(header))
      assert_eq(retry.read_all().binary(), b"123456789")
      assert_eq(fixture.command("loads"), "2")
    })
  })
}

///|
async test "only device requests count as attempted writes" {
  let fixture = sample(Headers)
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      server.run_forever((tcp, _) => fixture.serve(tcp))
    })
    @async.with_timeout(3000, () => {
      assert_eq(fixture.command("posts"), "0")
      let client = request(server.addr, "POST /check")
      defer client.close()
      assert_eq(
        client.read_until("\r\n"),
        Some("HTTP/1.1 405 Method Not Allowed"),
      )
      assert_eq(fixture.command("posts"), "1")
    })
  })
}

///|
/// The UI behaves identically for both stalls. Verify the difference on the wire.
async fn verify_stall(stall : Stall) -> Unit {
  let fixture = sample(stall)
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      server.run_forever((tcp, _) => fixture.serve(tcp))
    })
    @async.with_timeout(3000, () => {
      let first = request(server.addr, "GET /events")
      defer first.close()
      let headers = first.read_until("\r\n\r\n").unwrap()
      assert_true(headers.contains("text/event-stream"))
      assert_eq(first.read_until("\n\n"), Some("data: unverified idle"))
      assert_eq(fixture.command("disconnect"), "ok")
      assert_true(first.read_some() is None)
      let second = request(server.addr, "GET /events")
      defer second.close()
      while fixture.requests < 2 {
        @async.sleep(1)
      }
      if stall is Snapshot {
        assert_eq(second.read_until("\r\n\r\n"), Some(headers))
      }
      assert_true(@async.with_timeout_opt(50, () => second.read_some()) is None)
      assert_false(fixture.retired)
      second.close()
      while !fixture.retired {
        @async.sleep(1)
      }
    })
  })
}

///|
async test "the second stream stalls before the response headers" {
  verify_stall(Headers)
}

///|
async test "the second stream sends headers but no snapshot" {
  verify_stall(Snapshot)
}
