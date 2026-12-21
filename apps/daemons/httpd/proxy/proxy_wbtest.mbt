///|
async fn fixture(listener : @socket.TcpServer) -> (Peer, () -> Unit) {
  let socket = @socket.Tcp::connect(listener.local_addr())
  (
    { read: () => socket.read(), write: data => socket.write(data), },
    () => socket.close(),
  )
}

///|
async fn call(manager : @socket.Tcp) -> @protocol.Call {
  let head = manager.read_exactly(@protocol.PREFIX)
  @protocol.Call::decode(
    head + manager.read_exactly(@protocol.packet_size(head)),
  )
}

///|
async test "forward fragments before upload completion and stop at the declared response length" {
  @async.with_timeout(3000, () => {
    let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer listener.close()
    @async.with_task_group(group => {
      let prefix = group.spawn(() => {
        let manager = listener.accept()
        errdefer manager.close()
        let request = call(manager)
        assert_eq(request.kind, Change)
        assert_eq(request.target, "/api/v1/update")
        assert_eq(manager.read_exactly(3), b"abc")
        manager
      })
      group.spawn_bg(() => {
        let manager = prefix.wait()
        defer manager.close()
        assert_eq(manager.read_exactly(3), b"def")
        manager.write(
          @protocol.Answer::new(202, 3, operation="17").encode() + b"yes",
        )
        assert_eq(manager.read(), None)
      })
      let mut step = 0
      let answer = Buffer()
      let client : Peer = {
        read: () => {
          step += 1
          match step {
            1 => Some(b"POST /api/v1/update HTTP/1.1\r\nHost: ")
            2 =>
              Some(
                b"r\r\nAuthorization: Basic fixture\r\nContent-Length: 6\r\n\r\nabc",
              )
            3 => {
              prefix.wait() |> ignore
              Some(b"defGET / HTTP/1.1\r\nHost: other\r\n\r\n")
            }
            _ => fail("waited past the end of the upload")
          }
        },
        write: data => answer.write_bytesview(data),
      }
      exchange(
        client,
        "10.42.0.1",
        value => value == "Basic fixture",
        trace=false,
        () => fixture(listener),
      )
      let result = answer.to_bytes()
      let (reply, _) = @http1.response(result)
      assert_eq(reply.status, 202)
      assert_eq(reply.field("x-openlepus-operation"), Some(b"17"))
      assert_eq(reply.field("cache-control"), Some(b"no-store"))
      assert_eq(reply.field("connection"), Some(b"close"))
      assert_true(result.has_suffix(b"\r\n\r\n3\r\nyes\r\n0\r\n\r\n"))
    })
  })
}

///|
async test "a busy manager can reject a partial firmware upload before the browser sends the rest" {
  @async.with_timeout(3000, () => {
    let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer listener.close()
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let manager = listener.accept()
        defer manager.close()
        let request = call(manager)
        assert_eq(request.origin, "https://r")
        assert_eq(request.mime, "application/octet-stream")
        assert_eq(request.length, 50331648)
        assert_eq(manager.read_exactly(3), b"abc")
        manager.write(
          @protocol.Answer::new(
            409,
            4,
            lang="en",
            code="busy",
            params="{}",
            operation="18",
          ).encode() +
          b"Busy",
        )
        assert_eq(manager.read(), None)
      })
      let mut step = 0
      let answer = Buffer()
      let client : Peer = {
        read: () => {
          step += 1
          match step {
            1 =>
              Some(
                b"POST /api/v1/update HTTP/1.1\r\nHost: r\r\nAuthorization: Basic fixture\r\n" +
                b"Expect: 100-continue\r\nOrigin: https://r\r\nContent-Length: 50331648\r\n" +
                b"Content-Type: application/octet-stream\r\n\r\n",
              )
            2 => {
              assert_eq(answer.to_bytes(), @http1.continue_)
              Some(b"abc")
            }
            _ => {
              @async.sleep(10000)
              fail("kept reading the rejected upload")
            }
          }
        },
        write: data => answer.write_bytesview(data),
      }
      exchange(
        client,
        "10.42.0.1",
        value => value == "Basic fixture",
        trace=false,
        () => fixture(listener),
      )
      let result = answer.to_bytes()
      let (reply, _) = @http1.response(result[@http1.continue_.length():])
      assert_eq(reply.status, 409)
      assert_eq(reply.field("content-language"), Some(b"en"))
      assert_eq(reply.field("x-openlepus-code"), Some(b"busy"))
      assert_eq(reply.field("x-openlepus-params"), Some(b"{}"))
      assert_eq(reply.field("x-openlepus-operation"), Some(b"18"))
      assert_true(result.has_suffix(b"\r\n\r\n4\r\nBusy\r\n0\r\n\r\n"))
    })
  })
}

///|
priv suberror UploadAborted

///|
async test "interrupting a partial upload cancels the manager read without writing to a lost client" {
  @async.with_timeout(3000, () => {
    let session = @protocol.Exchange::new()
    guard session.request(
        b"POST /api/v1/update HTTP/1.1\r\nHost: r\r\nAuthorization: Basic fixture\r\n" +
        b"Content-Length: 6\r\n\r\nabc",
      )
      is Received(..) else {
      fail("missing request")
    }
    let plan = session.authorize("10.42.0.1", _ => true).unwrap()
    let sent = Buffer()
    let client : Peer = {
      read: () => raise UploadAborted,
      write: _ => fail("wrote to disconnected client"),
    }
    let manager : Peer = {
      read: () => {
        @async.sleep(10000)
        fail("waited for the missing upload")
      },
      write: data => sent.write_bytesview(data),
    }
    try relay(client, manager, session, plan, trace=false) catch {
      UploadAborted => assert_eq(sent.to_bytes(), plan.head + b"abc")
      err => raise err
    } noraise {
      _ => fail("lost client disconnect")
    }
  })
}

///|
async test "manager EOF before a response becomes one uncacheable gateway error" {
  let request = b"GET / HTTP/1.1\r\nHost: r\r\nAuthorization: Basic fixture\r\n\r\n"
  let session = @protocol.Exchange::new()
  guard session.request(request) is Received(..) else {
    fail("missing request")
  }
  let plan = session.authorize("10.42.0.1", _ => true).unwrap()
  let answer = Buffer()
  let client : Peer = {
    read: () => fail("unexpected client read"),
    write: data => answer.write_bytesview(data),
  }
  let manager : Peer = { read: () => None, write: _ => (), }
  relay(client, manager, session, plan, trace=false)
  let (reply, used) = @http1.response(answer.to_bytes())
  assert_eq(reply.status, 502)
  assert_eq(reply.field("cache-control"), Some(b"no-store"))
  assert_eq(answer.to_bytes().length(), used)
}

///|
async test "a WebSocket upgrade preserves coalesced frames in both directions" {
  @async.with_timeout(3000, () => {
    let handshake = b"GET /api/v1/ws HTTP/1.1\r\nHost: r\r\nOrigin: https://r\r\n" +
      b"Authorization: Basic fixture\r\nConnection: keep-alive, Upgrade\r\nUpgrade: websocket\r\n" +
      b"Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n"
    let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer listener.close()
    @async.with_task_group(group => {
      let answer = Buffer()
      let mut start = true
      let client : Peer = {
        read: () => {
          if start {
            start = false
            Some(handshake + b"first")
          } else {
            @async.sleep(10000)
            fail("tunnel did not cancel the reader on upstream EOF")
          }
        },
        write: data => answer.write_bytesview(data),
      }
      group.spawn_bg(() => {
        let manager = listener.accept()
        defer manager.close()
        let request = call(manager)
        assert_eq(request.origin, "https://r")
        assert_eq(request.kind, Watch)
        manager.write(@protocol.Answer::new(101, 0).encode() + b"second")
        assert_eq(manager.read_exactly(5), b"first")
        manager.write(b"third")
      })
      exchange(
        client,
        "10.42.0.1",
        value => value == "Basic fixture",
        trace=false,
        () => fixture(listener),
      )
      let result = answer.to_bytes()
      let (reply, used) = @http1.response(result)
      assert_eq(reply.status, 101)
      assert_eq(
        reply.field("sec-websocket-accept"),
        Some(b"s3pPLMBiTxaQ9kYGzzhZRbK+xOo="),
      )
      assert_eq(result[used:].to_owned(), b"secondthird")
    })
  })
}

///|
async test "a second fragmented header after Poll requires new credentials" {
  @async.with_timeout(3000, () => {
    let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer listener.close()
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let manager = listener.accept()
        defer manager.close()
        assert_eq(call(manager).kind, Poll)
        assert_eq(manager.read_exactly(2), b"{}")
        manager.write(
          @protocol.Answer::new(200, 1, mime=@protocol.EVENT_STREAM).encode() +
          b"x",
        )
        assert_eq(manager.read(), None)
      })
      let pieces = [
        b"POST /api/v1/events HTTP/1.1\r\nHost: r\r\nOrigin: https://r\r\nAuthorization: Basic fixture\r\nContent-Length: 2\r\nContent-Type: application/json\r\n\r\n{}",
        b"G", b"ET / HTTP/1.1\r\nHost: ", b"r\r\n\r\n",
      ]
      let pending = pieces.iter()
      let output = Buffer()
      let client : Peer = {
        read: () => pending.next(),
        write: data => output.write_bytesview(data),
      }
      exchange(client, "lan", token => token == "Basic fixture", trace=false, () => {
        fixture(listener)
      })
      assert_eq(pending.next(), None)
      let wire = output.to_bytes()
      let (first, used) = @http1.response(wire)
      assert_eq(first.status, 200)
      let body = b"1\r\nx\r\n0\r\n\r\n"
      assert_true(wire[used:].has_prefix(body))
      let (second, _) = @http1.response(wire[used + body.length():])
      assert_eq(second.status, 401)
    })
  })
}
