///|
test "subscription admission is read-only on both transports" {
  let headers = request_fields()
  headers[1] = @header.Header::of(":path", @model.EVENTS_PATH)
  headers.push(@header.Header::of("content-type", "application/json"))
  headers.push(@header.Header::of("content-length", "20"))
  assert_true(admit_http2(headers, "lan") is Err(403))
  let fields = [..headers, @header.Header::of("origin", "https://router:443")]
  let (live, _) = admit_http2(fields, "lan").unwrap()
  assert_eq(live.kind, Observe)
  assert_eq(live.encode()[3], b'\x05')
  assert_eq(Call::decode(live.encode()), live)
  let http1 = policy(
    b"POST /api/v1/events HTTP/1.1\r\nHost: r\r\nOrigin: https://r\r\nContent-Length: 20\r\nContent-Type: application/json\r\n\r\n",
  ).unwrap()
  assert_eq(http1.kind, Observe)
  assert_eq(http1.encode()[3], b'\x05')
  assert_eq(Call::decode(http1.encode()), http1)
  for
    wrong in [
      { ..live, kind: Change, },
      { ..live, target: "/api/v1/config", },
      { ..http1, length: 4097, },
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
  let revision = "a".repeat(64)
  let live = Answer::decode({ ..accepted, revision, }.encode(), events=true)
  assert_eq(live.revision, revision)
  assert_true(
    live
    .http2_headers()
    .contains(@header.Header::of("x-openlepus-ui", revision)),
  )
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
test "the finite rescue handoff carries the fixed origin on both transports" {
  let ready = Answer::new(200, b"data: ready\n\n".length(), mime=EVENT_STREAM)
  let origin = @header.Header::of(
    "access-control-allow-origin", "https://rescue.local",
  )
  assert_true(external(ready).fields.contains(origin))
  assert_true(ready.http2_headers().contains(origin))
}
