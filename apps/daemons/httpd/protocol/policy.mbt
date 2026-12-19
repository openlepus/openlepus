///|
pub const MANAGER = "127.0.0.1:8787"

///|
/// Rebuild each request from the fields the manager consumes. Credentials,
/// hop-by-hop fields and caller-supplied management metadata stop here.
fn admit(
  request : @http1.Request,
  address : String,
  verify : (String) -> Bool,
) -> Result[@http1.Request, Int32] {
  guard request.version == "HTTP/1.1" && request.target =~ re"^/[!-~]*$" else {
    return Err(400)
  }
  let headers : Map[String, String] = Map([])
  for field in request.fields {
    let (name, value) = field.ascii()
    match name {
      "host"
      | "authorization"
      | "content-length"
      | "content-type"
      | "origin"
      | "cookie"
      | "accept-language"
      | "upgrade"
      | "connection"
      | "sec-websocket-key"
      | "sec-websocket-version"
      | "expect" => {
        guard !headers.contains(name) else { return Err(400) }
        headers[name] = value
      }
      _ => ()
    }
  }
  guard headers.get("host") is Some(host) &&
    host =~ re"^[a-zA-Z0-9.\u{2d}]+(:[0-9]{1,5})?$" else {
    return Err(400)
  }
  guard headers.get("authorization") is Some(auth) && verify(auth) else {
    return Err(401)
  }
  guard request.verb == "GET" || request.verb == "POST" else { return Err(405) }
  let length = match request.body {
    Empty => 0
    Sized(n) => n
    Chunked | Closed => return Err(400)
  }
  // A single canonical length must agree with the parser and be representable
  // within the route limit before any bytes go to the loopback socket.
  if headers.get("content-length") is Some(value) && value != length.to_string() {
    return Err(400)
  }
  let update = request.target == @model.AdminAction::System(Install).path()
  if @http.body_error(length, install=update, get=request.verb == "GET")
    is Some(code) {
    return Err(code)
  }
  if headers.get("expect") is Some(expect) &&
    expect.to_lower() != "100-continue" {
    return Err(417)
  }
  let fields = [
    @header.Header::of("x-admin-host", host),
    @header.Header::of("x-admin-address", address),
  ]
  for name in ["content-type", "origin", "cookie", "accept-language"] {
    if headers.get(name) is Some(value) {
      fields.push(@header.Header::of(name, value))
    }
  }
  let ws = request.target == @model.WS_PATH && headers.contains("upgrade")
  if ws {
    guard headers.get("connection") is Some(connection) &&
      headers.get("sec-websocket-key") is Some(key) &&
      @http.websocket_upgrade(
        get=request.verb == "GET",
        websocket=headers["upgrade"].to_lower() == "websocket",
        connection=connection
          .to_lower()
          .split(",")
          .any(token => token.trim() == "upgrade"),
        version13=headers.get("sec-websocket-version") == Some("13"),
      ) else {
      return Err(400)
    }
    fields.push(@header.Header::of("connection", "Upgrade"))
    fields.push(@header.Header::of("upgrade", "websocket"))
    fields.push(@header.Header::of("sec-websocket-key", key))
    fields.push(@header.Header::of("sec-websocket-version", "13"))
  }
  Ok(
    @http1.Request::of(
      request.verb,
      request.target,
      host=MANAGER,
      fields~,
      body=if request.verb == "POST" { Sized(length) } else { Empty },
      keep_alive=ws,
    ),
  )
}

///|
fn secure_fields() -> Array[@header.Header] {
  [
    @header.Header::of("x-frame-options", "DENY"),
    @header.Header::of("cache-control", "no-store"),
  ]
}

///|
fn refused(status : Int32, target~ : String = "") -> Bytes {
  let fields = secure_fields()
  if status == 401 {
    fields.push(
      @header.Header::of("www-authenticate", "Basic realm=\"OpenLepus OS\""),
    )
  } else if status == 405 {
    let verb = if @model.AdminAction::parse(target) is Some(_) {
      "POST"
    } else {
      "GET"
    }
    fields.push(@header.Header::of("allow", verb))
  }
  @http1.Response::of(status, fields~, keep_alive=false).encode()
}

///|
fn protect(reply : @http1.Response) -> @http1.Response {
  let fields = secure_fields()
  for field in reply.fields {
    match field.name {
      b"content-type"
      | b"content-language"
      | b"vary"
      | b"set-cookie"
      | b"x-openlepus-code"
      | b"x-openlepus-params"
      | b"x-openlepus-operation"
      | b"allow"
      | b"sec-websocket-accept" => fields.push(field)
      _ => ()
    }
  }
  if reply.status == 101 {
    fields.push(@header.Header::of("connection", "Upgrade"))
    fields.push(@header.Header::of("upgrade", "websocket"))
  }
  @http1.Response::of(
    reply.status,
    fields~,
    body=reply.body,
    keep_alive=reply.status == 101,
  )
}
