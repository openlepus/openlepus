///|
let home = b"GET / HTTP/1.1\r\nHost: r\r\nAuthorization: Basic fixture\r\n\r\n"

///|
fn admitted(request : Bytes) -> (@protocol.Exchange, @protocol.Forward) raise {
  let session = @protocol.Exchange::new()
  guard session.request(request) is Received(..) else { fail("missing head") }
  let plan = session
    .authorize("10.42.0.1", auth => auth == "Basic fixture")
    .unwrap()
  (session, plan)
}

///|
test "admission consumes one fragmented request and never forwards credentials" {
  let session = @protocol.Exchange::new()
  assert_true(session.request(b"GET / HTTP/1.1\r\nHo") is Incomplete)
  assert_true(
    session.request(b"st: r\r\nAuthorization: Basic fixture\r\n\r\n" + home)
    is Received(home=true),
  )
  let plan = session.authorize("10.42.0.1", _ => true).unwrap()
  assert_eq(plan.interim, None)
  assert_eq(plan.body_ms, None)
  assert_eq(plan.reply_ms, 60000)
  let (request, used) = @http1.request(plan.head)
  assert_eq(used, plan.head.length())
  assert_eq(request.field("authorization"), None)
  assert_eq(request.field("host"), Some(b"127.0.0.1:8787"))
  assert_true(session.authorize("10.42.0.1", _ => true) is Err(_))
}

///|
test "a partial header, EOF or refusal never produces a manager request" {
  for input in [b"", b"GET / HTTP/1.1\r\nHost: "] {
    let session = @protocol.Exchange::new()
    if !input.is_empty() {
      assert_true(session.request(input) is Incomplete)
    }
    guard session.request(b"") is Rejected(wire) else { fail("accepted EOF") }
    let (response, _) = @http1.response(wire)
    assert_eq(response.status, 400)
    assert_eq(session.failed(GatewayError), None)
  }
  let session = @protocol.Exchange::new()
  assert_true(session.request(home) is Received(..))
  guard session.authorize("10.42.0.1", _ => false) is Err(wire) else {
    fail("accepted invalid credentials")
  }
  let (response, _) = @http1.response(wire)
  assert_eq(response.status, 401)
  assert_eq(session.failed(RequestTimeout), None)
}

///|
test "upload only until a manager response, even with late client bytes" {
  let (session, plan) = admitted(
    b"POST /api/v1/update HTTP/1.1\r\nHost: r\r\nAuthorization: Basic fixture\r\n" +
    b"Expect: 100-continue\r\nContent-Length: 50331648\r\n\r\nabc",
  )
  assert_eq(plan.interim, Some(@http1.continue_))
  assert_eq(plan.body_ms, Some(130000))
  assert_eq(plan.reply_ms, 150000)
  assert_true(session.upload(None) is Write(b"abc"))
  assert_true(session.upload(None) is Read)
  assert_true(session.reply(b"HTTP/1.1 409 Conflict\r\n") is None)
  assert_true(session.upload(Some(b"de")) is Write(b"de"))
  assert_true(
    session.reply(b"Content-Length: 4\r\n\r\nBu")
    is Some(Response(_, status=409)),
  )
  assert_true(session.upload(Some(b"late")) is End(b""))
  assert_eq(session.failed(RequestTimeout), None)
  assert_true(session.download(None) is Write(b"Bu"))
  assert_true(session.download(None) is Read)
  assert_true(session.download(Some(b"sy")) is Write(b"sy"))
  assert_true(session.download(None) is End(b""))
  assert_eq(session.failed(GatewayError), None)
}

///|
test "a completed request and chunked reply stop before pipelined bytes" {
  let (session, plan) = admitted(
    b"POST /api/v1/config HTTP/1.1\r\nHost: r\r\nAuthorization: Basic fixture\r\n" +
    b"Content-Length: 3\r\n\r\n",
  )
  assert_eq(plan.body_ms, Some(10000))
  assert_eq(plan.reply_ms, 60000)
  assert_true(session.upload(None) is Read)
  assert_true(session.upload(Some(b"abc" + home)) is Write(b"abc"))
  assert_true(session.upload(None) is End(b""))
  assert_true(
    session.reply(
      b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nyes\r\n" +
      b"0\r\nX-Other: hidden\r\n\r\nextra",
    )
    is Some(Response(_, status=200)),
  )
  assert_true(session.download(None) is Write(b"3\r\nyes\r\n"))
  assert_true(session.download(None) is End(b"0\r\n\r\n"))
}

///|
test "explicit failure events retire the exchange and select one error response" {
  for
    (reason, expected) in [
      (@protocol.RequestTimeout, 408),
      (GatewayTimeout, 504),
      (GatewayError, 502),
    ] {
    let (session, _) = admitted(home)
    let (reply, _) = @http1.response(session.failed(reason).unwrap())
    assert_eq(reply.status, expected)
    assert_eq(reply.field("cache-control"), Some(b"no-store"))
    assert_eq(session.failed(reason), None)
  }
  let session = @protocol.Exchange::new()
  assert_true(session.request(b"GET / ") is Incomplete)
  let (reply, _) = @http1.response(session.failed(RequestTimeout).unwrap())
  assert_eq(reply.status, 408)
}

///|
test "switching hands off exactly the bytes following each HTTP head" {
  let (session, _) = admitted(
    b"GET /api/v1/ws HTTP/1.1\r\nHost: r\r\nAuthorization: Basic fixture\r\n" +
    b"Connection: Upgrade\r\nUpgrade: websocket\r\nSec-WebSocket-Key: fixture\r\n" +
    b"Sec-WebSocket-Version: 13\r\n\r\nfirst",
  )
  let response = b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n" +
    b"Connection: Upgrade\r\nSec-WebSocket-Accept: accepted\r\n\r\nsecond"
  guard session.reply(response) is Some(Upgrade(head, to_manager~, to_client~)) else {
    fail("missing handoff")
  }
  let (reply, _) = @http1.response(head)
  assert_eq(reply.status, 101)
  assert_eq(to_manager, b"first")
  assert_eq(to_client, b"second")
  assert_eq(session.failed(GatewayError), None)
  let (ordinary, _) = admitted(home)
  try ordinary.reply(response) catch {
    _ => assert_true(ordinary.failed(GatewayError) is Some(_))
  } noraise {
    _ => fail("switched without a client upgrade")
  }
}
