///|
#borrow(code)
extern "C" fn reserve(code : Bytes, length : Int32) -> Int32 = "reserve_upload"

///|
let current : Ref[@installer.Stream?] = { val: None, }

///|
extern "C" fn free_upload() -> Unit = "release_upload"

///|
fn release() -> Unit {
  if current.val is Some(stream) {
    stream.close()
    current.val = None
    free_upload()
  }
}

///|
extern "C" fn restart() -> Unit = "restart_board"

///|
fn interactive() -> Bool {
  true
}

///|
fn authorize(req : @http_parser.Request, action : Int32) -> Int32 {
  guard (action == 1 && req.get_full_url() == b"/install"[:]) ||
    (action == 2 && req.get_full_url() == b"/repair"[:]) else {
    return -405
  }
  guard req.get_header(b"x-openlepus-confirm") is Some(code) &&
    code.length() == 16 &&
    req.get_header(b"content-type") == Some(b"application/octet-stream"[:]) &&
    req.get_header(b"origin") is Some(origin) &&
    req.get_header(b"host") is Some(host) &&
    origin == (b"http://" + host.to_owned())[:] else {
    return -403
  }
  guard req.get_header(b"content-length") is Some(size) && size.length() <= 8 else {
    return -413
  }
  let mut length = 0
  for i in 0..<size.length() {
    let n = size[i].to_int() - 48
    guard n >= 0 && n <= 9 else { return -413 }
    length = length * 10 + n
  }
  guard length >= 1792 && length <= 50331648 else { return -413 }
  match reserve(code.to_owned(), length) {
    0 => {
      current.val = Some(@installer.Stream::new(action, length))
      length
    }
    1 => -403
    _ => -503
  }
}

///|
fn append(body : BytesView) -> Bool {
  guard current.val is Some(stream) else { return false }
  stream.append(body)
  true
}

///|
fn signal(data : Bytes) -> Bool {
  emit(data, data.length())
  send() == 0
}

///|
fn apply(action : Int32, _length : Int32) -> Unit {
  guard current.val is Some(stream) else { return }
  guard signal(
    b"HTTP/1.0 200 OK\r\nContent-Type: text/plain\r\nCache-Control: no-store\r\nConnection: close\r\n\r\nreceived\n",
  ) else {
    return
  }
  let result = stream.finish(() => signal(b"verified\n"))
  let code = match result {
    0 => if action == 1 { b"installed\n" } else { b"repaired\n" }
    2 => b"update_invalid\n"
    3 | 4 => b"wrong_disk\n"
    _ => b"update_failed\n"
  }
  ignore(signal(code))
  if result == 0 {
    close()
    release()
    restart()
  }
}

///|
fn asset(path : BytesView) -> Int32 {
  if path == b"/transfer.js"[:] {
    6
  } else if path == b"/recovery.wasm"[:] {
    7
  } else {
    404
  }
}

///|
fn resource(route : Int32) -> Unit {
  if route == 6 {
    reply(
      b"HTTP/1.0 200 OK\r\nContent-Type: text/javascript\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n",
      bridge,
    )
  } else {
    reply(
      b"HTTP/1.0 200 OK\r\nContent-Type: application/wasm\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n",
      wasm,
    )
  }
}
