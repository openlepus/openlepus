///|
/// Browsers supply Origin on WebSocket handshakes. Keep access local even
/// when a remote page tries to open the loopback service. CLI clients may
/// omit Origin, but the Host must still refer to this listener.
fn local_origin(req : @http.RequestHeader, address : @socket.Addr) -> Bool {
  guard req.headers.get("Host") is Some(host) else { return false }
  let suffix = if address.port == 80 { "" } else { ":\{address.port}" }
  guard host == "127.0.0.1" + suffix || host == "localhost" + suffix else {
    return false
  }
  if @env.get_env_var("OPENLEPUS_ROLE") == Some("router") {
    guard req.headers.get("X-Admin-Host") is Some(external) else {
      return false
    }
    return req.headers.get("Origin") == Some("https://" + external)
  }
  match req.headers.get("Origin") {
    None => true
    Some(origin) => origin == "http://" + host
  }
}

///|
async fn stream(
  req : @http.RequestHeader,
  conn : @http.ServerConnection,
  address : @socket.Addr,
  hub : @feed.Hub,
) -> Unit {
  guard local_origin(req, address) else {
    reply(req, conn, 403, "local_only")
    return
  }
  let ws = @websocket.from_http_server(req, conn)
  defer ws.close()
  let subscription = hub.connect()
  defer subscription.close()
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true) <| () => {
      while true {
        let frame = subscription.next()
        @async.with_timeout(5000, () => ws.send_text(frame.encode()))
      }
    }
    while true {
      let message = ws.recv()
      guard message.kind is Text else {
        ws.send_close(code=UnsupportedData)
        return
      }
      let input = @async.with_timeout(5000, () => read_command(message))
      guard input is Some(text) else {
        ws.send_close(code=MessageTooBig)
        return
      }
      let cmd = @model.decode_command(text) catch {
        _ => {
          ws.send_close(
            code=PolicyViolation,
            reason="Invalid dashboard command",
          )
          return
        }
      }
      subscription.apply(cmd)
    }
  })
}

///|
/// Bound the entire command, including fragmented messages.
async fn read_command(message : @websocket.Message) -> String? {
  let buffer = @buffer.Buffer()
  while message.read() is Some(bytes) {
    guard bytes.length() <= 4096 - buffer.length() else { return None }
    buffer.write_bytesview(bytes)
  }
  Some(@utf8.decode(buffer.to_bytes()))
}
