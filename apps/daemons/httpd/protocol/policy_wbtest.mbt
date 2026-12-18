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
