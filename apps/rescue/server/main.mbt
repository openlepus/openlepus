///|
const RESCUE_ADDRESS : UInt32 = 0x0a00020fU

///|
#borrow(mac)
extern "C" fn listen(
  port : Int32,
  dedicated : Bool,
  mac : Bytes,
  address : UInt32,
  mask : UInt32,
  gateway : UInt32,
) -> Int32 = "listen_port"

///|
#borrow(out)
extern "C" fn poll_peers(out : FixedArray[UInt32], capacity : Int32) -> Int32 = "poll_peers"

///|
extern "C" fn select_peer(index : Int32, expired : Bool) -> Int32 = "select_peer"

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
// Each slot reports age, idle time and flags (present, input or EOF).
// Consume at most one chunk per pump and resume after the selected slot.
fn accept(
  peers : FixedArray[UInt32],
  sessions : FixedArray[Session?],
  next : Int32,
) -> Int32 {
  let count = peers.length() / 3
  while poll_network(peers) {
    for n in 0..<count {
      let i = (next + n) % count
      let flags = peers[i * 3 + 2]
      if flags == 0 {
        continue
      }
      match
        @rescue.request_poll(
          peers[i * 3],
          peers[i * 3 + 1],
          upload=sessions[i] is Some({ owns_upload: true, .. }),
          ready=(flags & 2U) != 0,
        ) {
        Wait => continue
        Ready => return select_peer(i, false)
        Expired => return select_peer(i, true)
      }
    }
  }
  -1
}

///|
extern "C" fn peer_capacity() -> Int32 = "peer_capacity"

///|
extern "C" fn receive_capacity() -> Int32 = "receive_capacity"

///|
#borrow(buf)
extern "C" fn receive(buf : FixedArray[Byte], capacity : Int32) -> Int32 = "receive_chunk"

///|
// Borrow static page fragments for one synchronous copy into lwIP's
// transmit buffer. No response-sized allocation on the firmware heap.
#borrow(header, body, tail)
extern "C" fn send_parts(
  header : Bytes,
  h : Int32,
  body : Bytes,
  n : Int32,
  tail : Bytes,
  t : Int32,
) -> Int32 = "transmit"

///|
extern "C" fn send_capacity() -> Int32 = "send_capacity"

///|
extern "C" fn close() -> Unit = "release_peer"

///|
let inspect_compact : Ref[(() -> @rescue.Media)?] = Ref(None)

///|
let prepare_identity : Ref[(() -> Bool)?] = Ref(None)

///|
let rescue_mac : Ref[Bytes] = Ref(b"\x52\x54\x00\x00\x03\x01")

///|
fn inspect_media(full~ : Bool = false) -> @rescue.Media {
  guard platform.block_io() else { return Unavailable }
  if platform.media(media_open()) is Some(outcome) {
    return outcome
  }
  defer media_close()
  if inspect_compact.val is Some(check) {
    return check()
  }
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
      ScanBlank =>
        probe.blank(
          match scan_blank() {
            1 => Some(true)
            0 => Some(false)
            _ => None
          },
        )
      Done(result) => return result
    }
  }
  Unreadable
}

///|
fn send(header : Bytes, body : Bytes, tail : Bytes) -> Bool {
  let room = send_capacity()
  let h = header.length()
  let n = body.length()
  let t = tail.length()
  h <= room &&
  n <= room - h &&
  t <= room - h - n &&
  send_parts(header, h, body, n, tail, t) == 0
}

///|
fn reply(header : Bytes, body : Bytes) -> Unit {
  ignore(send(header, body, b""))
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
      self.route = self.admit(req)
      if self.owns_upload {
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
    Diagnostics => reply(SCRIPT_HEADER, diagnostics)
    Page(english~, ..) =>
      emit_page(
        observed.val.media,
        english,
        b"HTTP/1.0 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nX-Frame-Options: DENY\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n",
      )
    Logo => reply(MARK_HEADER, logo)
    Recovery => reply(SCRIPT_HEADER, recovery)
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
  if prepare_identity.val is Some(prepare) && !prepare() {
    console("OpenLepus Rescue: identity unavailable\r\n\u0000")
    return 1
  }
  publish(Idle, media=inspect_media())
  // Writable and local service profiles must never fall back to WAN or LAN.
  let gateway = if platform.block_io() { 0x0a000202U } else { 0U }
  let port = listen(
    LISTEN_PORT,
    interactive() || dedicated.val,
    rescue_mac.val,
    RESCUE_ADDRESS,
    0xffffff00U,
    gateway,
  )
  guard port > 0 else { abort("listen") }
  (start_services.val)()
  defer (stop_services.val)()
  announce_listener(port)
  let sessions : FixedArray[Session?] = FixedArray::make(peer_capacity(), None)
  let buf = FixedArray::make(receive_capacity(), b'\x00')
  let peers = FixedArray::make(3 * sessions.length(), 0U)
  let mut next = 0
  for ;; {
    let peer = accept(peers, sessions, next)
    guard peer >= 0 && peer < sessions.length() else { break 1 }
    next = (peer + 1) % sessions.length()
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

///|
fn scan_blank() -> Int32 {
  let sectors = @rescue.BLOCK_BYTES / @rescue.SECTOR_BYTES
  for pos = 0; pos < @rescue.DIRECT_SECTORS; pos = pos + sectors {
    if dedicated.val && pos % (8 * sectors) == 0 {
      pump_network()
    }
    let status = blank_step(pos)
    guard status == 1 else { return status }
  }
  1
}
