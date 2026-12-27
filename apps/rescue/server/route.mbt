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
fn rescue_get(path : BytesView) -> Route {
  if path == b"/en"[:] {
    Page(english=true, check=false)
  } else if path == TRANSFER_PATH[:] {
    Asset(Bridge)
  } else if path == @rescue.EVENTS_PATH[:] {
    Events
  } else if path == b"/diagnostics.js"[:] {
    Diagnostics(Bridge)
  } else if path == b"/diagnostics.wasm"[:] {
    Diagnostics(Wasm)
  } else if interactive() && path == b"/recovery.wasm"[:] {
    Asset(Wasm)
  } else {
    NotFound
  }
}

///|
fn upload_headers(req : @http_parser.Request, code : BytesView) -> Bool {
  guard code.length() == 16 &&
    req.get_header(b"content-type") is Some(content_type) &&
    content_type == b"application/octet-stream"[:] &&
    req.get_header(b"origin") is Some(origin) &&
    req.get_header(b"host") is Some(host) else {
    return false
  }
  if inspect_compact.val is Some(_) {
    return origin == b"https://rescue.local"[:] && host == b"rescue.local"[:]
  }
  origin is [b'h', b't', b't', b'p', b':', b'/', b'/', .. authority] &&
  authority == host
}

///|
/// The confirmation stays in this parser callback. Only a successful
/// reservation lets the session accept body chunks and release the buffer.
fn Session::admit(self : Session, req : @http_parser.Request) -> Route {
  let path = req.get_url()
  match
    @routes.rescue(
      req.get_case_sensitive_method(),
      path,
      mark=MARK_PATH[:],
      transfer=TRANSFER_PATH[:],
      serve_transfer=true,
    ) {
    Home => return Page(english=false, check=false)
    Mark => return Logo
    Transfer => return Asset(Bridge)
    OtherGet => return rescue_get(path)
    MethodNotAllowed => return MethodNotAllowed
    Submit => ()
  }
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
      if req.get_header(b"accept") is Some(accept) &&
        accept == b"application/json"[:] {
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
