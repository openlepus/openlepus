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
  let request = @protocol.Call::decode(plan.head)
  assert_eq(request.host, "r")
  assert_eq(request.address, "10.42.0.1")
  assert_eq(request.target, "/")
  assert_eq(request.encode(), plan.head)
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
  let rejection = @protocol.Answer::new(409, 4).encode()
  assert_true(session.reply(rejection[:3].to_owned()) is None)
  assert_true(session.upload(Some(b"de")) is Write(b"de"))
  assert_true(
    session.reply(rejection[3:].to_owned()) is Some(Response(_, status=409)),
  )
  assert_true(session.upload(Some(b"late")) is End(b""))
  assert_eq(session.failed(RequestTimeout), None)
  assert_true(session.download(Some(b"Bu")) is Write(b"2\r\nBu\r\n"))
  assert_true(session.download(None) is Read)
  assert_true(session.download(Some(b"sy")) is Write(b"2\r\nsy\r\n"))
  assert_true(session.download(None) is End(b"0\r\n\r\n"))
  assert_eq(session.failed(GatewayError), None)
}

///|
test "a completed request stops before pipelined bytes and replies are length bounded" {
  let (session, plan) = admitted(
    b"POST /api/v1/config HTTP/1.1\r\nHost: r\r\nAuthorization: Basic fixture\r\n" +
    b"Content-Length: 3\r\n\r\n",
  )
  assert_eq(plan.body_ms, Some(10000))
  assert_eq(plan.reply_ms, 60000)
  assert_true(session.upload(None) is Read)
  assert_true(session.upload(Some(b"abc" + home)) is Write(b"abc"))
  assert_true(session.upload(None) is End(b""))
  let head = @protocol.Answer::new(200, 3).encode()
  guard session.reply(head + b"ye") is Some(Response(wire, status=200)) else {
    fail("missing response")
  }
  assert_true(wire.has_suffix(b"2\r\nye\r\n"))
  assert_true(session.download(None) is Read)
  assert_true(session.download(Some(b"s")) is Write(b"1\r\ns\r\n"))
  assert_true(session.download(None) is End(b"0\r\n\r\n"))
  let (other, _) = admitted(home)
  try other.reply(head + b"yesextra") catch {
    _ => ()
  } noraise {
    _ => fail("excess body")
  }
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
  let response = @protocol.Answer::new(101, 0).encode() + b"second"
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

///|
test "refuse truncated, oversized, unknown version and wrong direction messages" {
  let (_, plan) = admitted(home)
  for n in 0..<plan.head.length() {
    try @protocol.Call::decode(plan.head[:n].to_owned()) catch {
      _ => ()
    } noraise {
      _ => fail("accepted truncated request")
    }
  }
  for
    bytes in [
      b"OL\x02" + plan.head[3:].to_owned(),
      b"OL\x01\x01\x7f\xff\xff\xff",
      b"OL\x01\x01\xff\xff\xff\xff",
      @protocol.Answer::new(200, 0).encode(),
      plan.head + b"x",
    ] {
    try @protocol.Call::decode(bytes) catch {
      _ => ()
    } noraise {
      _ => fail("invalid request accepted")
    }
  }
}

///|
test "every two-piece split of a reply retains the operation and length" {
  let answer = @protocol.Answer::new(202, 4, operation="op-5").encode()
  for n in 1..<answer.length() {
    let (session, _) = admitted(home)
    assert_eq(session.reply(answer[:n].to_owned()) is None, true)
    guard session.reply(answer[n:].to_owned() + b"done")
      is Some(Response(wire, status=202)) else {
      fail("missing result")
    }
    let (reply, used) = @http1.response(wire)
    assert_eq(reply.field("x-openlepus-operation"), Some(b"op-5"))
    assert_eq(wire[used:].to_owned(), b"4\r\ndone\r\n")
  }
}

///|
test "reject malformed response fields before sending the first external byte" {
  for
    answer in [
      @protocol.Answer::new(200, 1, code="one\r\ntwo"),
      @protocol.Answer::new(202, 1, operation="\u{010a}"),
      @protocol.Answer::new(200, 1, params="\u{007f}"),
      @protocol.Answer::new(204, 1),
      @protocol.Answer::new(304, 1),
      @protocol.Answer::new(101, 0, lang="en"),
      @protocol.Answer::new(101, 1),
    ] {
    let (session, _) = admitted(home)
    try session.reply(answer.encode()) catch {
      _ => {
        let (error, _) = @http1.response(session.failed(GatewayError).unwrap())
        assert_eq(error.status, 502)
        assert_eq(session.failed(GatewayError), None)
      }
    } noraise {
      _ => fail("accepted invalid reply")
    }
  }
}

///|
test "a partial local response never appends an HTTP error or a final chunk" {
  let (session, _) = admitted(home)
  let first = @protocol.Answer::new(200, 3).encode() + b"a"
  guard session.reply(first) is Some(Response(wire, status=200)) else {
    fail("missing header")
  }
  let (response, _) = @http1.response(wire)
  assert_true(response.body is Chunked)
  try session.download(Some(b"")) catch {
    _ => assert_eq(session.failed(GatewayError), None)
  } noraise {
    _ => fail("accepted truncated body")
  }
}
