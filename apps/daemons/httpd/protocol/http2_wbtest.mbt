///|
fn request_fields() -> Array[@header.Header] {
  [
    @header.Header::of(":method", "POST"),
    @header.Header::of(":path", "/api/v1/update"),
    @header.Header::of(":scheme", "https"),
    @header.Header::of(":authority", "router:443"),
    @header.Header::of("authorization", "Basic fixture"),
  ]
}

///|
test "authenticate every stream and normalize split cookies before negotiating" {
  let verify = (auth : String) => auth == "Basic fixture"
  let fields = request_fields()
  let header = (k : String, v : String) => @header.Header::of(k, v)
  let (call, expects) = admit_http2(
    [
      ..fields,
      header("host", "router:443"),
      header("cookie", "other=1"),
      header("cookie", "openlepus_lang=en"),
      header("x-admin-address", "untrusted"),
      header("origin", "https://router:443"),
      header("expect", "100-Continue"),
      header("content-length", "60000"),
    ],
    "lan",
    verify,
  ).unwrap()
  assert_true(call.english && expects && call.upload())
  assert_eq(call.address, "lan")
  assert_eq(call.host, "router:443")
  assert_eq(call.origin, "https://router:443")
  assert_eq(call.length, 60000)
  for
    (name, value, status) in [
      ("host", "other", 400),
      ("authorization", "Basic fixture", 400),
      ("content-length", "0001", 400),
      ("expect", "other", 417),
      ("content-length", "50331649", 413),
    ] {
    assert_true(
      admit_http2([..fields, header(name, value)], "lan", verify) is Err(n) &&
      n == status,
    )
  }
  assert_true(admit_http2(fields, "lan", _ => false) is Err(401))
  fields[2] = header(":scheme", "http")
  assert_true(admit_http2(fields, "lan", verify) is Err(400))
  fields[2] = header(":scheme", "https")
  fields.remove(3) |> ignore
  assert_true(admit_http2(fields, "lan", verify) is Err(400))
  fields.push(header("host", "router"))
  assert_true(admit_http2(fields, "lan", verify) is Ok(_))
}

///|
test "preserve refusal and operation fields without HTTP/1.1 framing" {
  let fields = request_fields()
  assert_true(
    http2_rejection(405, fields).contains(@header.Header::of("allow", "POST")),
  )
  assert_true(
    http2_rejection(405, []).contains(@header.Header::of("allow", "GET")),
  )
  assert_true(
    http2_rejection(401, []).contains(
      @header.Header::of("www-authenticate", "Basic realm=\"OpenLepus OS\""),
    ),
  )
  let answer = Answer::new(202, 2, lang="en", operation="17", code="saving")
  let headers = answer.http2_headers()
  for
    (k, v) in [
      (":status", "202"),
      ("x-openlepus-operation", "17"),
      ("x-openlepus-code", "saving"),
      ("vary", "Cookie, Accept-Language"),
      ("content-language", "en"),
      ("cache-control", "no-store"),
    ] {
    assert_true(headers.contains(@header.Header::of(k, v)))
  }
  assert_false(
    headers.any(h => h.name == b"connection" || h.name == b"transfer-encoding"),
  )
  try Answer::new(101, 0).http2_headers() catch {
    _ => ()
  } noraise {
    _ => fail("unexpected upgrade")
  }
}

///|
test "first request and fragmented follow-up heads have independent absolute deadlines" {
  let clock = FrameClock::new(0L)
  let first = @http2.Frame::Headers(
    stream_id=1,
    fragment=b"x",
    end_headers=true,
    end_stream=true,
    priority=None,
    padding=0,
  ).encode()
  clock.feed(@http2.preface, 100L)
  clock.feed(@http2.Frame::Settings(params=[], ack=false).encode(), 200L)
  assert_eq(clock.remaining(300L), Some(9700))
  clock.feed(first, 500L)
  assert_eq(clock.remaining(600L), None)
  let part = @http2.Frame::Headers(
    stream_id=3,
    fragment=b"x",
    end_headers=false,
    end_stream=true,
    priority=None,
    padding=0,
  ).encode()
  let last = @http2.Frame::Continuation(
    stream_id=3,
    fragment=b"abc",
    end_headers=true,
  ).encode()
  for elapsed in [9999L, 10000L, 10001L] {
    for
      (prefix, tail) in [
        (@http2.preface, first),
        (@http2.preface + first[:9].to_owned(), first[9:].to_owned()),
        (
          @http2.preface + first + part + last[:10].to_owned(),
          last[10:].to_owned(),
        ),
      ] {
      let c = FrameClock::new(0L)
      c.feed(prefix, 0L)
      try c.feed(tail, elapsed) catch {
        _ => assert_true(elapsed >= 10000L)
      } noraise {
        _ => {
          assert_true(elapsed < 10000L)
          assert_eq(c.remaining(elapsed), None)
        }
      }
    }
  }
  clock.feed(part[:1].to_owned(), 20000L)
  clock.feed(part[1:].to_owned() + last[:10].to_owned(), 28000L)
  assert_eq(clock.remaining(29999L), Some(1))
  assert_eq(clock.remaining(30000L), Some(0))
}
