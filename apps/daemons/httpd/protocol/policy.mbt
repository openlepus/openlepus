///|
/// Rebuild each request from the fields the manager consumes. Credentials,
/// hop-by-hop fields and caller-supplied management metadata stop here.
fn admit(request : @http1.Request, address : String) -> Result[Call, Int32] {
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
      | "accept-encoding"
      | "accept-language"
      | "upgrade"
      | "connection"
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
  let observe = request.target == @model.EVENTS_PATH
  if observe {
    guard request.verb == "POST" else { return Err(405) }
    guard headers.get("origin") == Some("https://" + host) else {
      return Err(403)
    }
    guard headers.get("content-type") == Some("application/json") && length > 0 else {
      return Err(400)
    }
    guard length <= MAX_SELECTION else { return Err(413) }
  }
  if headers.contains("upgrade") {
    return Err(400)
  }
  let lang = @ui.negotiate(
    headers.get("accept-language").unwrap_or(""),
    cookie=headers.get("cookie").unwrap_or(""),
  )
  Ok({
    kind: if observe {
      Observe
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
    gzip: request.verb == "GET" &&
    @http.accepts_gzip(headers.get("accept-encoding").unwrap_or("")),
  })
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
  if status == 405 {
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
pub fn refused(status : Int32, target~ : String = "") -> Bytes {
  let fields = refusal_fields(status, target)
  @http1.Response::of(status, fields~, keep_alive=false).encode()
}

///|
fn external(answer : Answer) -> @http1.Response raise {
  let fields = secure_fields()
  guard answer.status >= 200 else { fail("unexpected informational response") }
  for
    (name, value) in [
      ("content-type", answer.mime),
      ("content-language", answer.lang),
      ("x-openlepus-code", answer.code),
      ("x-openlepus-params", answer.params),
      ("x-openlepus-operation", answer.operation),
      ("x-openlepus-ui", answer.revision),
    ] {
    if !value.is_empty() {
      fields.push(@header.Header::of(name, value))
    }
  }
  // Only the fixed, finite boot signal may cross the Rescue origin.
  // Management subscriptions always use the open-ended envelope.
  if answer.mime == EVENT_STREAM && answer.length > 0 && answer.status == 200 {
    fields.push(
      @header.Header::of("access-control-allow-origin", "https://rescue.local"),
    )
  }
  if answer.gzip {
    fields.push(@header.Header::of("content-encoding", "gzip"))
  }
  if answer.status == 200 && answer.mime != EVENT_STREAM {
    fields.push(@header.Header::of("vary", "Accept-Encoding"))
  }
  if !answer.lang.is_empty() {
    fields.push(@header.Header::of("vary", "Cookie, Accept-Language"))
  }
  if answer.status == 405 {
    fields.push(@header.Header::of("allow", "GET"))
  }
  @http1.Response::of(answer.status, fields~, body=Chunked, keep_alive=false)
}
