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
/// The transport discards expired input and keeps waiting peers in place.
fn poll_code(action : @rescue.Poll) -> Int32 {
  match action {
    Expired => -1
    Wait => 0
    Ready => 1
  }
}

///|
#export_name("poll_request")
pub fn poll_request(age : UInt32, idle : UInt32, upload : Int32, ready : Int32) -> Int32 {
  poll_code(@rescue.request_poll(age, idle, upload=upload != 0, ready=ready != 0))
}

///|
extern "C" fn peer_capacity() -> Int32 = "peer_capacity"

///|
extern "C" fn receive_capacity() -> Int32 = "receive_capacity"

///|
#borrow(buf)
extern "C" fn receive(buf : FixedArray[Byte], capacity : Int32) -> Int32 = "receive_chunk"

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
  let buf = FixedArray::make(@rescue.SECTOR_BYTES, b'\x00')
  let probe = @rescue.MediaProbe::new(interactive=interactive(), full~)
  for ;; {
    match probe.action() {
      ReadSector(lba) => {
        let data = if sector(lba, buf) == 0 {
          Some(Bytes::from_array(buf[:]))
        } else {
          None
        }
        probe.sector(lba, data)
      }
      ScanBlank => probe.blank(match blank() {
        1 => Some(true)
        0 => Some(false)
        _ => None
      })
      Done(result) => return result
    }
  }
  Unreadable
}

///|
fn reply(header : Bytes, body : Bytes) -> Unit {
  emit(header, header.length())
  emit(body, body.length())
  ignore(send())
}

///|
/// The platform supplies a bounded number of independent request slots. A
/// session can own the single installer only after its headers were accepted.
priv struct Session {
  parser : @http_parser.Parser
  mut route : Route
  mut count : Int32
  mut owns_upload : Bool
}

///|
fn Session::new() -> Session? {
  let parser = @http_parser.Parser::new(
    algorithm=Scalar,
    max_header_bytes=4096,
    max_headers=48,
  ) catch {
    _ => return None
  }
  Some({ parser, route: Awaiting, count: 0, owns_upload: false, })
}

///|
fn Session::consume(self : Session, data : BytesView) -> Bool {
  let result = self.parser.feed(
    data,
    on_request=fn(req) {
      guard self.route is Awaiting else {
        self.route = BadRequest
        return Stop
      }
      self.route = select_route(req, observed.val.media)
      if self.route is Upload(_) {
        self.owns_upload = true
        Continue
      } else {
        Stop
      }
    },
    on_body=fn(body, _) {
      guard self.route is Upload(length) &&
        body.length() <= length - self.count &&
        append(body) else {
        self.route = BadRequest
        return Stop
      }
      self.count += body.length()
      Continue
    },
  ) catch {
    _ => return false
  }
  guard !self.owns_upload || result.consumed() == data.length() else {
    return false
  }
  if self.route.needs_input(self.count) {
    return true
  }
  self.respond()
  false
}

///|
fn Session::respond(self : Session) -> Unit {
  let route = self.route
  if route is (Check | Page(check=true, ..)) {
    publish(Checking)
    publish(Idle, media=inspect_media(full=true))
  }
  match route {
    Awaiting => return
    Upload(length) => {
      guard self.count == length && self.parser.is_idle() else { return }
      apply()
    }
    Events => subscribe()
    Check => reply(b"HTTP/1.0 204 No Content\r\nConnection: close\r\n\r\n", b"")
    Diagnostics(kind) =>
      reply(
        kind.header(),
        match kind {
          Bridge => diagnostics
          Wasm => observer
        },
      )
    Page(english~, ..) =>
      reply(
        b"HTTP/1.0 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nX-Frame-Options: DENY\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n",
        page(observed.val.media, english),
      )
    Logo =>
      reply(
        b"HTTP/1.0 200 OK\r\nContent-Type: image/webp\r\nConnection: close\r\n\r\n",
        logo,
      )
    Asset(kind) => reply(kind.header(), resource(kind))
    Forbidden =>
      reply(b"HTTP/1.0 403 Forbidden\r\nConnection: close\r\n\r\n", b"denied\n")
    TooLarge =>
      reply(
        b"HTTP/1.0 413 Too Large\r\nConnection: close\r\n\r\n", b"update_invalid\n",
      )
    Unavailable =>
      reply(
        b"HTTP/1.0 503 Unavailable\r\nConnection: close\r\n\r\n", b"update_failed\n",
      )
    BadRequest =>
      reply(
        b"HTTP/1.0 400 Bad Request\r\nConnection: close\r\n\r\n", b"update_invalid\n",
      )
    MethodNotAllowed =>
      reply(
        b"HTTP/1.0 405 Method Not Allowed\r\nAllow: GET\r\nConnection: close\r\n\r\n",
        b"",
      )
    NotFound =>
      reply(b"HTTP/1.0 404 Not Found\r\nConnection: close\r\n\r\n", b"")
  }
}

///|
#export_name("openlepus_main")
pub fn run() -> Int32 {
  publish(Idle, media=inspect_media())
  guard listen(80) == 0 else { abort("listen") }
  let sessions : FixedArray[Session?] = FixedArray::make(peer_capacity(), None)
  let buf = FixedArray::make(receive_capacity(), b'\x00')
  for ;; {
    let peer = accept()
    guard peer >= 0 && peer < sessions.length() else { break 1 }
    let n = receive(buf, buf.length())
    if n > 0 {
      if sessions[peer] is None {
        sessions[peer] = Session::new()
      }
      if sessions[peer] is Some(session) &&
        session.consume(Bytes::from_array(buf[:n])[:]) {
        continue
      }
    }
    if sessions[peer] is Some({ owns_upload: true, .. }) {
      release()
    }
    sessions[peer] = None
    close()
  }
}
