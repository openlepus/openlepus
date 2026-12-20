///|
priv enum Asset {
  Bridge
  Wasm
}

///|
fn Asset::header(self : Asset) -> Bytes {
  match self {
    Bridge => SCRIPT_HEADER
    Wasm =>
      b"HTTP/1.0 200 OK\r\nContent-Type: application/wasm\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
  }
}

///|
priv enum Route {
  Awaiting
  Page(english~ : Bool, check~ : Bool)
  Logo
  Events
  Check
  Diagnostics(Asset)
  Asset(Asset)
  Upload(Int32)
  BadRequest
  Forbidden
  NotFound
  MethodNotAllowed
  TooLarge
  Unavailable
}

///|
fn Route::needs_input(self : Route, received : Int32) -> Bool {
  match self {
    Awaiting => true
    Upload(length) => received < length
    _ => false
  }
}

///|
fn get_route(path : BytesView) -> Route {
  if path == b"/"[:] {
    Page(english=false, check=false)
  } else if path == b"/en"[:] {
    Page(english=true, check=false)
  } else if path == MARK_PATH[:] {
    Logo
  } else if path == @rescue.EVENTS_PATH[:] {
    Events
  } else if path == b"/diagnostics.js"[:] {
    Diagnostics(Bridge)
  } else if path == b"/diagnostics.wasm"[:] {
    Diagnostics(Wasm)
  } else if interactive() && path == TRANSFER_PATH[:] {
    Asset(Bridge)
  } else if interactive() && path == b"/recovery.wasm"[:] {
    Asset(Wasm)
  } else {
    NotFound
  }
}

///|
fn upload_headers(req : @http_parser.Request, code : BytesView) -> Bool {
  guard code.length() == 16 &&
    req.get_header(b"content-type") == Some(b"application/octet-stream"[:]) &&
    req.get_header(b"origin") is Some(origin) &&
    req.get_header(b"host") is Some(host) else {
    return false
  }
  origin.length() == 7 + host.length() &&
  origin[:7] == b"http://"[:] &&
  origin[7:] == host
}

///|
/// The confirmation stays in this parser callback. Only a successful
/// reservation lets the session accept body chunks and release the buffer.
fn Session::admit(self : Session, req : @http_parser.Request) -> Route {
  let verb = req.get_case_sensitive_method()
  let path = req.get_url()
  if verb == b"GET"[:] {
    return get_route(path)
  }
  guard verb == b"POST"[:] else { return MethodNotAllowed }
  let code = req.get_header(b"x-openlepus-confirm").unwrap_or(b""[:])
  match
    observed.val.post(
      platform,
      path,
      req.get_full_url(),
      writable=interactive(),
      headers_ok=upload_headers(req, code),
      size=req.get_header(b"content-length"),
    ) {
    MethodNotAllowed => MethodNotAllowed
    Unavailable => Unavailable
    Forbidden => Forbidden
    TooLarge => TooLarge
    Check(english~) =>
      if req.get_header(b"accept") == Some(b"application/json"[:]) {
        Check
      } else {
        Page(english~, check=true)
      }
    Reserve(action, length) =>
      match begin_upload(action, code.to_owned(), length) {
        0 => {
          self.owns_upload = true
          Upload(length)
        }
        1 => Forbidden
        _ => Unavailable
      }
  }
}
