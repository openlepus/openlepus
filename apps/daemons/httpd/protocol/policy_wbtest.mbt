///|
fn policy(raw : Bytes) -> Result[Call, Int32] {
  let (request, _) = @http1.request(raw) catch {
    err => return Err(err.status())
  }
  admit(request, "10.42.0.1", value => value == "session=fixture").map(pair => {
    pair.0
  })
}

///|
test "Basic credentials never admit a page or API and are not forwarded" {
  let verify = (cookie : String) => cookie == "session=fixture"
  for target in ["/", "/web.wasm", "/api/v1/system"] {
    let (request, _) = @http1.request(
      @utf8.encode(
        "GET " +
        target +
        " HTTP/1.1\r\nHost: r\r\nAuthorization: Basic fixture\r\n\r\n",
      ),
    )
    let result = admit(request, "lan", verify)
    assert_true(result is Err(_))
  }
  let (authenticated, _) = @http1.request(
    b"GET /api/v1/system HTTP/1.1\r\nHost: r\r\nCookie: session=fixture\r\nAuthorization: Basic fixture\r\n\r\n",
  )
  let (call, _) = admit(authenticated, "lan", verify).unwrap()
  assert_false(@utf8.decode(call.encode()).contains("Basic fixture"))
  let (duplicate, _) = @http1.request(
    b"GET /api/v1/system HTTP/1.1\r\nHost: r\r\nAuthorization: Basic fixture\r\nAuthorization: Basic fixture\r\n\r\n",
  )
  assert_true(admit(duplicate, "lan", verify) is Err(400))
}

///|
test "only authenticated dashboard headers and trusted address metadata reach the manager" {
  let wire = b"GET / HTTP/1.1\r\nHost: localhost:9443\r\n" +
    b"X-Admin-Host: other\r\nX-Admin-Address: other\r\nProxy-Authorization: other\r\n" +
    b"Accept-Language: en\r\nCookie: session=fixture\r\nConnection: keep-alive\r\n\r\n"
  let (parsed, _) = @http1.request(wire)
  let (request, _) = admit(parsed, "10.42.0.1", value => {
    value == "session=fixture"
  }).unwrap()
  assert_eq(request, {
    kind: Read,
    target: "/",
    host: "localhost:9443",
    address: "10.42.0.1",
    origin: "",
    mime: "",
    length: 0,
    english: true,
  })
  assert_eq(Call::decode(request.encode()), request)
}

///|
test "only unauthenticated home navigates to the form; APIs fail without a challenge" {
  assert_true(policy(b"GET / HTTP/1.1\r\nHost: r\r\n\r\n") is Err(303))
  assert_true(policy(b"GET /login HTTP/1.1\r\nHost: r\r\n\r\n") is Ok(_))
  assert_true(
    policy(
      b"GET /api/v1/system HTTP/1.1\r\nHost: r\r\nAuthorization: Basic fixture\r\n\r\n",
    )
    is Err(401),
  )
  let (answer, _) = @http1.response(refused(401))
  assert_eq(answer.field("www-authenticate"), None)
  assert_eq(answer.field("cache-control"), Some(b"no-store"))
  assert_eq(answer.field("x-frame-options"), Some(b"DENY"))
  assert_false(answer.keep_alive)
  let (redirect, _) = @http1.response(refused(303, target="/"))
  assert_eq(redirect.field("location"), Some(b"/login"))
}

///|
test "login and logout require same-origin form posts" {
  let login = b"POST /login HTTP/1.1\r\nHost: r\r\nContent-Type: application/x-www-form-urlencoded\r\n"
  let length = b"Content-Length: 2\r\n\r\n"
  assert_true(policy(login + length) is Err(403))
  assert_true(policy(login + b"Origin: https://other\r\n" + length) is Err(403))
  assert_true(
    policy(login + b"Origin: https://r\r\nContent-Length: 513\r\n\r\n")
    is Err(413),
  )
  assert_true(policy(login + b"Origin: https://r\r\n" + length) is Ok(_))
  assert_true(policy(b"GET /logout HTTP/1.1\r\nHost: r\r\n\r\n") is Err(405))
  assert_true(policy(b"POST /logout HTTP/1.1\r\nHost: r\r\n\r\n") is Err(403))
}

///|
test "an unsupported method advertises the dashboard or action method" {
  let raw = b"PUT / HTTP/1.1\r\nHost: r\r\nCookie: session=fixture\r\n\r\n"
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
  let base = b"Host: r\r\nCookie: session=fixture\r\n"
  let length = base + b"Content-Length: "
  assert_true(policy(ordinary + length + b"8192\r\n\r\n") is Ok(_))
  assert_true(policy(ordinary + length + b"8193\r\n\r\n") is Err(413))
  assert_true(policy(update + length + b"50331648\r\n\r\n") is Ok(_))
  assert_true(policy(update + length + b"50331649\r\n\r\n") is Err(413))
  for
    header in [
      b"Content-Length: 1\r\nContent-Length: 1", b"Content-Length: 1\r\nTransfer-Encoding: chunked",
      b"Transfer-Encoding: chunked", b"Cookie: session=fixture", b"Origin: https://r\r\nOrigin: https://other",
      b"Host: other", b"Connection: Upgrade\r\nUpgrade: example",
    ] {
    assert_true(policy(ordinary + base + header + b"\r\n\r\n") is Err(400))
  }
}
