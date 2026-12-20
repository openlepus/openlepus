///|
priv enum Asset {
  Bridge
  Wasm
}

///|
fn Asset::header(self : Asset) -> Bytes {
  match self {
    Bridge =>
      b"HTTP/1.0 200 OK\r\nContent-Type: text/javascript\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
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
fn select_route(req : @http_parser.Request, media : @rescue.Media) -> Route {
  let path = req.get_url()
  let verb = req.get_case_sensitive_method()
  if verb == b"POST"[:] {
    guard platform.block_io() else { return MethodNotAllowed }
    if observed.val.stage.busy() {
      return Unavailable
    }
    if media == Unverified && (path == b"/check"[:] || path == b"/en/check"[:]) {
      if req.get_header(b"accept") == Some(b"application/json"[:]) {
        return Check
      }
      return Page(english=path == b"/en/check"[:], check=true)
    }
    guard interactive() else { return MethodNotAllowed }
    return authorize(req, media.action())
  }
  guard verb == b"GET"[:] else { return MethodNotAllowed }
  if path == b"/"[:] {
    Page(english=false, check=false)
  } else if path == b"/en"[:] {
    Page(english=true, check=false)
  } else if path == b"/mark.webp"[:] {
    Logo
  } else if path == @rescue.EVENTS_PATH[:] {
    Events
  } else if path == b"/diagnostics.js"[:] {
    Diagnostics(Bridge)
  } else if path == b"/diagnostics.wasm"[:] {
    Diagnostics(Wasm)
  } else if interactive() && path == b"/transfer.js"[:] {
    Asset(Bridge)
  } else if interactive() && path == b"/recovery.wasm"[:] {
    Asset(Wasm)
  } else {
    NotFound
  }
}

///|
fn authorize(
  req : @http_parser.Request,
  requested : @rescue.Operation?,
) -> Route {
  guard requested is Some(action) && req.get_full_url() == action.path()[:] else {
    return MethodNotAllowed
  }
  guard req.get_header(b"x-openlepus-confirm") is Some(code) &&
    code.length() == 16 &&
    req.get_header(b"content-type") == Some(b"application/octet-stream"[:]) &&
    req.get_header(b"origin") is Some(origin) &&
    req.get_header(b"host") is Some(host) &&
    origin == (b"http://" + host.to_owned())[:] else {
    return Forbidden
  }
  // The board accepts at most 48 MiB. Eight decimal digits fit an Int32.
  guard req.get_header(b"content-length") is Some(size) && size.length() <= 8 else {
    return TooLarge
  }
  let mut length = 0
  for i in 0..<size.length() {
    let n = size[i].to_int() - b'0'.to_int()
    guard n >= 0 && n <= 9 else { return TooLarge }
    length = length * 10 + n
  }
  // At least the signed header and a sector each for kernel and initramfs.
  let min_length = @rescue.SIGNED_HEADER_BYTES + 2 * @rescue.SECTOR_BYTES
  guard length >= min_length && length <= @rescue.MAX_PACKAGE_BYTES else {
    return TooLarge
  }
  // reserve_upload in platform/efi/rescue/upload.c distinguishes an
  // incorrect authorization code from an unavailable upload buffer.
  match begin_upload(action, code.to_owned(), length) {
    0 => Upload(length)
    1 => Forbidden
    _ => Unavailable
  }
}
