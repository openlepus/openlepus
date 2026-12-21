///|
/// Rebuild each request from the fields the manager consumes. Credentials,
/// hop-by-hop fields and caller-supplied management metadata stop here.
fn admit(
  request : @http1.Request,
  address : String,
  verify : (String) -> Bool,
) -> Result[(Call, String?), Int32] {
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
  // within the route limit before any bytes go to the management socket.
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
  let poll = request.target == @model.EVENTS_PATH
  if poll {
    guard request.verb == "POST" else { return Err(405) }
    guard headers.get("origin") == Some("https://" + host) else {
      return Err(403)
    }
    guard headers.get("content-type") == Some("application/json") && length > 0 else {
      return Err(400)
    }
    guard length <= MAX_SELECTION else { return Err(413) }
  }
  let ws = request.target == @model.WS_PATH && headers.contains("upgrade")
  let key = if ws {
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
    Some(key)
  } else {
    None
  }
  let lang = @ui.negotiate(
    headers.get("accept-language").unwrap_or(""),
    cookie=headers.get("cookie").unwrap_or(""),
  )
  Ok(
    (
      {
        kind: if poll {
          Poll
        } else if ws {
          Watch
        } else if request.verb == "GET" {
          Read
        } else {
          Change
        },
        target: request.target,
        address,
        host,
        length,
        origin: headers.get("origin").unwrap_or(""),
        mime: headers.get("content-type").unwrap_or(""),
        english: lang == En,
      },
      key,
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
fn refusal_fields(status : Int32, target : String) -> Array[@header.Header] {
  let fields = secure_fields()
  if status == 401 {
    fields.push(
      @header.Header::of("www-authenticate", "Basic realm=\"OpenLepus OS\""),
    )
  } else if status == 405 {
    let verb = if target == @model.EVENTS_PATH ||
      @model.AdminAction::parse(target) is Some(_) {
      "POST"
    } else {
      "GET"
    }
    fields.push(@header.Header::of("allow", verb))
  }
  fields
}

///|
fn refused(status : Int32, target~ : String = "") -> Bytes {
  let fields = refusal_fields(status, target)
  @http1.Response::of(status, fields~, keep_alive=false).encode()
}

///|
fn external(
  answer : Answer,
  key : String?,
  reuse~ : Bool = false,
) -> @http1.Response raise {
  let fields = secure_fields()
  if answer.status == 101 {
    guard key is Some(k) else { fail("unsolicited upgrade") }
    fields.push(@header.Header::of("connection", "Upgrade"))
    fields.push(@header.Header::of("upgrade", "websocket"))
    fields.push(@header.Header::of("sec-websocket-accept", @upgrade.accept(k)))
    return @http1.Response::of(101, fields~, keep_alive=true)
  }
  for
    (name, value) in [
      ("content-type", answer.mime),
      ("content-language", answer.lang),
      ("x-openlepus-code", answer.code),
      ("x-openlepus-params", answer.params),
      ("x-openlepus-operation", answer.operation),
    ] {
    if !value.is_empty() {
      fields.push(@header.Header::of(name, value))
    }
  }
  if !answer.lang.is_empty() {
    fields.push(@header.Header::of("vary", "Cookie, Accept-Language"))
  }
  if answer.status == 405 {
    fields.push(@header.Header::of("allow", "GET"))
  }
  @http1.Response::of(answer.status, fields~, body=Chunked, keep_alive=reuse)
}
