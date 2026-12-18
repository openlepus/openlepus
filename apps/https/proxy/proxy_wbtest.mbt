///|
fn policy(raw : Bytes) -> Result[@http1.Request, Int32] {
  let (request, _) = @http1.request(raw) catch {
    err => return Err(err.status())
  }
  admit(request, "10.42.0.1", value => value == "Basic fixture")
}

///|
test "only authenticated dashboard headers and trusted address metadata reach the manager" {
  // Same synthetic SHA-512-crypt record as the setup-card verifier.
  let users = "admin:$6$salt$ghQ6Rhatj/sug12c6v8Ao/bXUoyJ1O1SqdumufgGEO3b3NYPvm/dSWDKWfNm1VxFoFiy/cw9eRaY0xu4GDQSU/"
  let wire = b"GET / HTTP/1.1\r\nHost: localhost:9443\r\nAuthorization: Basic YWRtaW46aGVsbG8=\r\n" +
    b"X-Admin-Host: other\r\nX-Admin-Address: other\r\nProxy-Authorization: other\r\n" +
    b"Accept-Language: en\r\nCookie: lang=en\r\nConnection: keep-alive\r\n\r\n"
  let (parsed, _) = @http1.request(wire)
  let request = admit(parsed, "10.42.0.1", value => @auth.verify(users, value)).unwrap()
  assert_eq(request.field("host"), Some(b"127.0.0.1:8787"))
  assert_eq(request.field("x-admin-address"), Some(b"10.42.0.1"))
  assert_eq(request.field("x-admin-host"), Some(b"localhost:9443"))
  assert_eq(request.field("cookie"), Some(b"lang=en"))
  assert_eq(request.field("accept-language"), Some(b"en"))
  assert_eq(request.field("connection"), Some(b"close"))
  assert_eq(request.field("authorization"), None)
  assert_eq(request.field("proxy-authorization"), None)
  assert_eq(request.fields.length(), 6)
}

///|
test "unauthenticated requests are challenged before the manager gets any connection" {
  assert_true(policy(b"GET / HTTP/1.1\r\nHost: r\r\n\r\n") is Err(401))
  assert_true(
    policy(b"POST / HTTP/1.1\r\nHost: r\r\nAuthorization: invalid\r\n\r\n")
    is Err(401),
  )
  let (challenge, _) = @http1.response(refused(401))
  assert_eq(
    challenge.field("www-authenticate"),
    Some(b"Basic realm=\"OpenLepus OS\""),
  )
  assert_eq(challenge.field("cache-control"), Some(b"no-store"))
  assert_eq(challenge.field("x-frame-options"), Some(b"DENY"))
  assert_false(challenge.keep_alive)
}

///|
test "an unsupported method advertises the dashboard or action method" {
  let raw = b"PUT / HTTP/1.1\r\nHost: r\r\nAuthorization: Basic fixture\r\n\r\n"
  assert_true(policy(raw) is Err(405))
  let (page, _) = @http1.response(refused(405, target="/"))
  let (action, _) = @http1.response(refused(405, target="/api/v1/update"))
  assert_eq(page.field("allow"), Some(b"GET"))
  assert_eq(action.field("allow"), Some(b"POST"))
}

///|
test "one bounded request body per connection, larger only for firmware" {
  let ordinary = b"POST /api/v1/config HTTP/1.1\r\n"
  let update = b"POST /api/v1/update HTTP/1.1\r\n"
  let base = b"Host: r\r\nAuthorization: Basic fixture\r\n"
  let length = base + b"Content-Length: "
  assert_true(policy(ordinary + length + b"8192\r\n\r\n") is Ok(_))
  assert_true(policy(ordinary + length + b"8193\r\n\r\n") is Err(413))
  assert_true(policy(update + length + b"50331648\r\n\r\n") is Ok(_))
  assert_true(policy(update + length + b"50331649\r\n\r\n") is Err(413))
  for
    header in [
      b"Content-Length: 1\r\nContent-Length: 1", b"Content-Length: 1\r\nTransfer-Encoding: chunked",
      b"Transfer-Encoding: chunked", b"Authorization: Basic fixture", b"Origin: https://r\r\nOrigin: https://other",
      b"Host: other",
    ] {
    assert_true(policy(ordinary + base + header + b"\r\n\r\n") is Err(400))
  }
}

///|
async test "forward fragments before upload completion and stop at the end of a chunked response" {
  @async.with_timeout(3000, () => {
    let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer listener.close()
    @async.with_task_group(group => {
      let prefix = group.spawn(() => {
        let manager = listener.accept()
        errdefer manager.close()
        guard manager.read_until(b"\r\n\r\n") is Some(request) else {
          fail("missing request")
        }
        assert_true(request.has_prefix(b"POST /api/v1/update HTTP/1.1"))
        assert_eq(manager.read_exactly(3), b"abc")
        manager
      })
      group.spawn_bg(() => {
        let manager = prefix.wait()
        defer manager.close()
        assert_eq(manager.read_exactly(3), b"def")
        manager.write(
          b"HTTP/1.1 202 Accepted\r\nTransfer-Encoding: chunked\r\n" +
          b"X-OpenLepus-Operation: 17\r\nCache-Control: public\r\n\r\n3\r\nyes\r\n0\r\n\r\n",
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
        () => @socket.Tcp::connect(listener.local_addr()),
      )
      let result = answer.to_bytes()
      let (reply, _) = @http1.response(result)
      assert_eq(reply.status, 202)
      assert_eq(reply.field("x-openlepus-operation"), Some(b"17"))
      assert_eq(reply.field("cache-control"), Some(b"no-store"))
      assert_eq(reply.field("connection"), Some(b"close"))
      assert_true(result.has_suffix(b"3\r\nyes\r\n0\r\n\r\n"))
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
        guard manager.read_until(b"\r\n\r\n", include_delimiter=true)
          is Some(head) else {
          fail("missing upload")
        }
        let (request, _) = @http1.request(head)
        assert_eq(request.field("origin"), Some(b"https://r"))
        assert_eq(
          request.field("content-type"),
          Some(b"application/octet-stream"),
        )
        assert_eq(request.field("content-length"), Some(b"50331648"))
        assert_eq(request.field("expect"), None)
        assert_eq(manager.read_exactly(3), b"abc")
        manager.write(
          b"HTTP/1.1 409 Conflict\r\nContent-Length: 4\r\nContent-Language: en\r\n" +
          b"X-OpenLepus-Code: busy\r\nX-OpenLepus-Params: {}\r\n" +
          b"X-OpenLepus-Operation: 18\r\n\r\nBusy",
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
        () => @socket.Tcp::connect(listener.local_addr()),
      )
      let result = answer.to_bytes()
      let (reply, _) = @http1.response(result[@http1.continue_.length():])
      assert_eq(reply.status, 409)
      assert_eq(reply.field("content-language"), Some(b"en"))
      assert_eq(reply.field("x-openlepus-code"), Some(b"busy"))
      assert_eq(reply.field("x-openlepus-params"), Some(b"{}"))
      assert_eq(reply.field("x-openlepus-operation"), Some(b"18"))
      assert_true(result.has_suffix(b"\r\n\r\nBusy"))
    })
  })
}

///|
priv suberror UploadAborted

///|
async test "interrupting a partial upload cancels the manager read without writing to a lost client" {
  @async.with_timeout(3000, () => {
    let server = @http1.Conn::new(Server)
    server.receive(
      b"POST /api/v1/update HTTP/1.1\r\nHost: r\r\nAuthorization: Basic fixture\r\n" +
      b"Content-Length: 6\r\n\r\nabc",
    )
    guard server.next() is Request(incoming) else { fail("missing request") }
    let outgoing = admit(incoming, "10.42.0.1", _ => true).unwrap()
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
    try relay(client, server, manager, outgoing, trace=false) catch {
      UploadAborted => assert_true(sent.to_bytes().has_suffix(b"\r\n\r\nabc"))
      err => raise err
    } noraise {
      _ => fail("lost client disconnect")
    }
  })
}

///|
async test "manager EOF before a response becomes one uncacheable gateway error" {
  let request = b"GET / HTTP/1.1\r\nHost: r\r\nAuthorization: Basic fixture\r\n\r\n"
  let server = @http1.Conn::new(Server)
  server.receive(request)
  guard server.next() is Request(incoming) else { fail("missing request") }
  let outgoing = admit(incoming, "10.42.0.1", _ => true).unwrap()
  let answer = Buffer()
  let client : Peer = {
    read: () => fail("unexpected client read"),
    write: data => answer.write_bytesview(data),
  }
  let manager : Peer = { read: () => None, write: _ => (), }
  relay(client, server, manager, outgoing, trace=false)
  assert_eq(answer.to_bytes(), refused(502))
}

///|
async test "a WebSocket upgrade preserves coalesced frames in both directions" {
  @async.with_timeout(3000, () => {
    let handshake = b"GET /api/v1/ws HTTP/1.1\r\nHost: r\r\nOrigin: https://r\r\n" +
      b"Authorization: Basic fixture\r\nConnection: keep-alive, Upgrade\r\nUpgrade: websocket\r\n" +
      b"Sec-WebSocket-Key: fixture\r\nSec-WebSocket-Version: 13\r\n\r\n"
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
        guard manager.read_until(b"\r\n\r\n", include_delimiter=true)
          is Some(head) else {
          fail("missing handshake")
        }
        let (request, _) = @http1.request(head)
        assert_eq(request.field("origin"), Some(b"https://r"))
        assert_eq(request.field("upgrade"), Some(b"websocket"))
        assert_eq(request.field("sec-websocket-key"), Some(b"fixture"))
        manager.write(
          b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n" +
          b"Connection: Upgrade\r\nSec-WebSocket-Accept: accepted\r\n\r\nsecond",
        )
        assert_eq(manager.read_exactly(5), b"first")
        manager.write(b"third")
      })
      exchange(
        client,
        "10.42.0.1",
        value => value == "Basic fixture",
        trace=false,
        () => @socket.Tcp::connect(listener.local_addr()),
      )
      let result = answer.to_bytes()
      let (reply, used) = @http1.response(result)
      assert_eq(reply.status, 101)
      assert_eq(reply.field("sec-websocket-accept"), Some(b"accepted"))
      assert_eq(result[used:].to_owned(), b"secondthird")
    })
  })
}
