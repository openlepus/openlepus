///|
test "subscription admission is read-only on both transports" {
  let headers = request_fields()
  headers[1] = @header.Header::of(":path", @model.EVENTS_PATH)
  headers.push(@header.Header::of("content-type", "application/json"))
  headers.push(@header.Header::of("content-length", "20"))
  let auth = (token : String) => token == "Basic fixture"
  assert_true(admit_http2(headers, "lan", auth) is Err(403))
  let fields = [..headers, @header.Header::of("origin", "https://router:443")]
  assert_true(admit_http2(fields, "lan", _ => false) is Err(401))
  let (live, _) = admit_http2(fields, "lan", auth).unwrap()
  assert_eq(live.kind, Observe)
  assert_eq(live.encode()[3], b'\x05')
  assert_eq(Call::decode(live.encode()), live)
  let poll = policy(
    b"POST /api/v1/events HTTP/1.1\r\nHost: r\r\nOrigin: https://r\r\nAuthorization: Basic fixture\r\nContent-Length: 20\r\nContent-Type: application/json\r\n\r\n",
  ).unwrap()
  assert_eq(poll.kind, Poll)
  assert_eq(poll.encode()[3], b'\x06')
  assert_eq(Call::decode(poll.encode()), poll)
  for
    wrong in [
      { ..live, kind: Change, },
      { ..live, target: "/api/v1/config", },
      { ..poll, length: 4097, },
      { ..live, length: 0, },
    ] {
    try Call::decode(wrong.encode()) catch {
      _ => ()
    } noraise {
      _ => fail("bad selection envelope")
    }
  }
}

///|
test "only an observation can start a sequence of bounded local events" {
  let accepted = Answer::new(200, 0, mime=EVENT_STREAM)
  assert_eq(Answer::decode(accepted.encode(), events=true), accepted)
  try Answer::decode(accepted.encode()) catch {
    _ => ()
  } noraise {
    _ => fail("unsolicited stream")
  }
  let packet = event_packet(Heartbeat)
  assert_eq(event_size(packet[:4].to_owned()), packet.length() - 4)
  let data = event_data(packet[4:].to_owned())
  assert_eq(
    @sse.events(@utf8.decode(data)[:])[0].data,
    @model.Frame::Heartbeat.encode(),
  )
  for
    bad in [b"", b"\x00\x00\x00\x00", b"\xff\xff\xff\xff", b"\x00\x02\x00\x01"] {
    try event_size(bad) catch {
      _ => ()
    } noraise {
      _ => fail("bad event length")
    }
  }
}

///|
test "only a completed batch can yield the connection to a separately authenticated request" {
  let poll = b"POST /api/v1/events HTTP/1.1\r\nHost: r\r\nOrigin: https://r\r\nAuthorization: Basic fixture\r\nContent-Length: 2\r\nContent-Type: application/json\r\n"
  let next = b"GET / HTTP/1.1\r\nHost: r\r\n\r\n"
  for
    (connection, status, reuse) in [
      (b"", 200, true),
      (b"Connection: close\r\n", 200, false),
      (b"", 400, false),
    ] {
    let session = Exchange::new()
    assert_true(
      session.request(poll + connection + b"\r\n{}" + next) is Received(..),
    )
    assert_true(session.authorize("lan", _ => true) is Ok(_))
    assert_true(session.upload(None) is Write(b"{}"))
    assert_true(session.upload(None) is End(_))
    assert_eq(session.following(), None)
    let head = Answer::new(status, 1, mime=EVENT_STREAM).encode()
    assert_true(session.reply(head + b"x") is Some(_))
    assert_true(session.download(None) is End(_))
    if reuse {
      let bytes = session.following().unwrap()
      assert_eq(bytes, next)
      assert_eq(session.following(), None)
      let fresh = Exchange::new()
      assert_true(fresh.request(bytes) is Received(..))
      guard fresh.authorize("lan", _ => true) is Err(wire) else {
        fail("inherited login")
      }
      assert_eq(@http1.response(wire).0.status, 401)
    } else {
      assert_eq(session.following(), None)
    }
  }
}
