///|
extern "C" fn media_open() -> Int32 = "media_open"

///|
extern "C" fn media_close() -> Unit = "media_close"

///|
#borrow(buf)
extern "C" fn sector(lba : Int32, buf : FixedArray[Byte]) -> Int32 = "media_sector"

///|
extern "C" fn blank() -> Int32 = "media_is_blank"

///|
extern "C" fn listen(port : Int32) -> Int32 = "listen_port"

///|
extern "C" fn accept() -> Int32 = "take_peer"

///|
#borrow(buf)
extern "C" fn receive(buf : FixedArray[Byte]) -> Int32 = "receive_chunk"

///|
#borrow(data)
extern "C" fn emit(data : Bytes, n : Int32) -> Unit = "emit_bytes"

///|
extern "C" fn send() -> Int32 = "transmit"

///|
extern "C" fn close() -> Unit = "release_peer"

///|
fn inspect_media(full~ : Bool = false) -> @rescue.Media {
  match media_open() {
    0 => return Missing
    1 => ()
    2 => return Multiple
    3 => return Unsupported
    _ => return Unreadable
  }
  defer media_close()
  let buf = FixedArray::make(512, b'\x00')
  guard sector(0, buf) == 0 else { return Unreadable }
  let mbr = Bytes::from_array(buf[:])
  let zero = Bytes::make(512, 0)
  if interactive() {
    guard sector(11, buf) == 0 else { return Unreadable }
    if Bytes::from_array(buf[:12]) == b"OLRC-install" {
      guard sector(8, buf) == 0 else { return Unreadable }
      if Bytes::from_array(buf[:]) == zero {
        return Incomplete
      }
    }
  }
  if mbr == zero {
    // Known metadata locations only. A negative sample cannot prove vacancy.
    for lba in [1, 10, 100352, 198656, 296959] {
      guard sector(lba, buf) == 0 else { return Unreadable }
      if Bytes::from_array(buf[:]) != zero {
        return Unsupported
      }
    }
    if !full {
      return Unverified
    }
    return match blank() {
      1 => Blank
      0 => Unsupported
      _ => Unreadable
    }
  }
  guard sector(10, buf) == 0 else { return Unreadable }
  guard @rescue.supported(mbr, Bytes::from_array(buf[:])) else {
    return Unsupported
  }
  for start in [100352, 198656] {
    guard sector(start, buf) == 0 else { return Unreadable }
    if @rescue.has_header(Bytes::from_array(buf[:])) {
      return Recognized
    }
  }
  Damaged
}

///|
fn reply(header : Bytes, body : Bytes) -> Unit {
  emit(header, header.length())
  emit(body, body.length())
  ignore(send())
}

///|
fn handle(buf : FixedArray[Byte], status : Ref[@rescue.Media]) -> Unit {
  let parser = @http_parser.Parser::new(
    algorithm=Scalar,
    max_header_bytes=4096,
    max_headers=48,
  ) catch {
    _ => return
  }
  // 0/1 localized pages, 2 logo, 3/4 disk checks, 5 upload, 6/7 client assets.
  // All other completed routes are HTTP errors.
  let mut route = -1
  let mut length = 0
  let mut count = 0
  defer release()
  while route == -1 || (route == 5 && count < length) {
    let n = receive(buf)
    guard n > 0 else { return }
    let data = Bytes::from_array(buf[:n])
    let result = parser.feed(
      data[:],
      on_request=fn(req) {
        guard route == -1 else {
          route = 400
          return Stop
        }
        let path = req.get_url()
        let verb = req.get_case_sensitive_method()
        route = if verb == b"POST"[:] &&
          status.val == Unverified &&
          path == b"/check"[:] {
          3
        } else if verb == b"POST"[:] &&
          status.val == Unverified &&
          path == b"/en/check"[:] {
          4
        } else if verb == b"POST"[:] {
          length = authorize(req, status.val.action())
          if length > 0 {
            5
          } else {
            -length
          }
        } else if verb != b"GET"[:] {
          405
        } else if path == b"/"[:] {
          0
        } else if path == b"/en"[:] {
          1
        } else if path == b"/mark.webp"[:] {
          2
        } else {
          asset(path)
        }
        if route == 5 {
          Continue
        } else {
          Stop
        }
      },
      on_body=fn(body, _) {
        guard route == 5 && body.length() <= length - count && append(body) else {
          route = 400
          return Stop
        }
        count += body.length()
        Continue
      },
    ) catch {
      _ => return
    }
    if route == 5 && result.consumed() != n {
      return
    }
  }
  if route == 5 {
    guard count == length && parser.is_idle() else { return }
    apply(status.val.action(), length)
    return
  }
  if route == 3 || route == 4 {
    status.val = inspect_media(full=true)
    route -= 3
  }
  match route {
    0 | 1 =>
      reply(
        b"HTTP/1.0 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nX-Frame-Options: DENY\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n",
        page(status.val, route == 1),
      )
    2 =>
      reply(
        b"HTTP/1.0 200 OK\r\nContent-Type: image/webp\r\nConnection: close\r\n\r\n",
        logo,
      )
    6 | 7 => resource(route)
    403 =>
      reply(b"HTTP/1.0 403 Forbidden\r\nConnection: close\r\n\r\n", b"denied\n")
    413 =>
      reply(
        b"HTTP/1.0 413 Too Large\r\nConnection: close\r\n\r\n", b"update_invalid\n",
      )
    503 =>
      reply(
        b"HTTP/1.0 503 Unavailable\r\nConnection: close\r\n\r\n", b"update_failed\n",
      )
    400 =>
      reply(
        b"HTTP/1.0 400 Bad Request\r\nConnection: close\r\n\r\n", b"update_invalid\n",
      )
    405 =>
      reply(
        b"HTTP/1.0 405 Method Not Allowed\r\nAllow: GET\r\nConnection: close\r\n\r\n",
        b"",
      )
    _ => reply(b"HTTP/1.0 404 Not Found\r\nConnection: close\r\n\r\n", b"")
  }
}

///|
fn main {
  let status : Ref[@rescue.Media] = { val: inspect_media(), }
  guard listen(80) == 0 else { abort("listen") }
  let buf = FixedArray::make(8192, b'\x00')
  while accept() == 0 {
    handle(buf, status)
    close()
  }
}
