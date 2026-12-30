///|
async test "only an immediate reset can satisfy the full DNS listener probe during connect" {
  expect_dns_refusal(() => {
    raise @os_error.OsError::from_errno(104, context="connect")
  })
  for code in [111, 110] {
    try
      expect_dns_refusal(() => {
        raise @os_error.OsError::from_errno(code, context="connect")
      })
    catch {
      @os_error.OsError(_, raw_code~, ..) => assert_eq(raw_code, code)
      err => raise err
    } noraise {
      _ => fail("unexpected connect failure accepted")
    }
  }
}

///|
async test "a live UDP probe retains its peer, expires once and drops pending work on restart" {
  @async.with_timeout(6000, () => {
    let socket = @socket.UdpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer socket.close()
    let target = socket.local_addr()
    let client = @socket.UdpClient(target)
    defer client.close()
    @async.with_task_group(group => {
      group.spawn_bg(() => serve_probe(socket), no_wait=true)
      let (ack, timer) = idle_probe(client, target)
      assert_true(ack < timer && timer >= 175L)
      client.send(b"WRab")
      expect_probe(client, b"ACab")
      // The group cancels and joins the worker while the timer is pending.
    })
    @async.with_task_group(group => {
      group.spawn_bg(() => serve_probe(socket), no_wait=true)
      expect_quiet(client)
      ignore(exchange_probe(client, b"cd", () => ()))
    })
    // A bound port with no servicing worker must not report success.
    probe_control(client)
  })
}

///|
async test "the service client checks a full page and preserves split and coalesced SSE frames" {
  @async.with_timeout(3000, () => {
    let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer listener.close()
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let page = listener.accept()
        defer page.close()
        guard page.read_until(b"\r\n\r\n") is Some(request) else {
          fail("no page request")
        }
        assert_true(request.has_prefix(b"GET / HTTP/1.1\r\n"))
        page.write(
          b"HTTP/1.0 200 OK\r\nContent-Type: text/html\r\n\r\n<!doctype html>",
        )
        page.write(b"<html></html>")
      })
      ignore(probe_page(listener.local_addr()))
      group.spawn_bg(() => {
        let stream = listener.accept()
        defer stream.close()
        stream.write(
          b"HTTP/1.0 200 OK\r\nContent-Type: text/event-stream\r\n\r\ndata: miss",
        )
        @async.pause()
        stream.write(b"ing idle\n\ndata: damaged idle\n\ndata: malformed\n\n")
      })
      let client = @socket.Tcp::connect(listener.local_addr())
      defer client.close()
      assert_eq(probe_event(client, first=true), {
        media: Missing,
        stage: Idle,
      })
      assert_eq(probe_event(client, first=false), {
        media: Damaged,
        stage: Idle,
      })
      let rejected = try {
        ignore(probe_event(client, first=false))
        false
      } catch {
        err if @async.is_being_cancelled() => raise err
        _ => true
      }
      assert_true(rejected)
    })
  })
}
