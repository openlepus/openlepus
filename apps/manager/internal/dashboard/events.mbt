///|
/// Only a complete read-only selection can open a feed. Report an explicit
/// rejection so other HTTP errors cannot disable history in the client.
fn invalid_selection() -> ResultBody {
  let body = b"Invalid dashboard selection"
  {
    head: @protocol.Answer::new(
      400,
      body.length(),
      code="invalid_selection",
      mime="text/plain",
    ),
    body,
  }
}

///|
async fn selection(body : &@io.BinaryReader) -> @model.Selection? {
  guard read_body(body, limit=@protocol.MAX_SELECTION) is Some(data) else {
    return None
  }
  Some(@model.Selection::decode(@utf8.decode(data))) catch {
    _ => None
  }
}

///|
fn subscribe(
  hub : @feed.Hub,
  choice : @model.Selection,
  batch~ : Bool = false,
) -> @feed.Subscription {
  let sub = hub.connect(batch~)
  sub.apply(Subscribe(choice.topics))
  if choice.watch is Some(id) {
    sub.apply(WatchHistory(id))
  }
  sub
}

///|
/// Give an HTTP/1.1 connection back after a bounded initial view. History
/// can arrive before the first snapshot and has its own availability.
async fn batch(
  hub : @feed.Hub,
  choice : @model.Selection,
  lang : @ui.Locale,
) -> ResultBody {
  let sub = subscribe(hub, choice, batch=true)
  defer sub.close()
  let out = @buffer.Buffer()
  let mut state = false
  let mut history = choice.watch is None
  ignore(
    @async.with_timeout_opt(2000, () => {
      for _ in 0..<4 {
        let frame = sub.next()
        match frame {
          Snapshot(_, _) | Unavailable => state = true
          History(_, _) => history = true
          _ => ()
        }
        let data = @utf8.encode(frame.encode())
        guard data.length() <= @protocol.MAX_EVENT else {
          fail("oversized event")
        }
        out.write_bytesview(@protocol.event_data(data))
        if state && history {
          break
        }
      }
    }),
  )
  guard state else { return message(lang, 503, Unavailable) }
  if !history && choice.watch is Some(id) {
    let missing : @model.Frame = History(id, None)
    out.write_bytesview(@protocol.event_data(@utf8.encode(missing.encode())))
  }
  out.write_bytesview(b"event: batch-end\ndata: next\n\n")
  asset(@protocol.EVENT_STREAM, out.to_bytes())
}

///|
async fn observe(
  stream : @raw_fd.RawFdStream,
  hub : @feed.Hub,
  choice : @model.Selection,
) -> Unit {
  let sub = subscribe(hub, choice)
  defer sub.close()
  @async.with_timeout(5000, () => {
    stream.write(
      @protocol.Answer::new(200, 0, mime=@protocol.EVENT_STREAM).encode(),
    )
  })
  @async.any([
    () => ignore(stream.read()),
    () => {
      while true {
        let packet = @protocol.event_packet(sub.next())
        @async.with_timeout(5000, () => stream.write(packet))
      }
    },
  ])
}

///|
/// The host demo accepts browser selections from this loopback listener only.
fn local_origin(req : @http.RequestHeader, address : @socket.Addr) -> Bool {
  guard req.headers.get("Host") is Some(host) else { return false }
  let suffix = if address.port == 80 { "" } else { ":\{address.port}" }
  (host == "127.0.0.1" + suffix || host == "localhost" + suffix) &&
  req.headers.get("Origin") == Some("http://" + host)
}

///|
async fn local_events(
  req : @http.RequestHeader,
  conn : @http.ServerConnection,
  address : @socket.Addr,
  hub : @feed.Hub,
) -> Unit {
  if req.meth != Post {
    return reply(req, conn, 405, Method)
  }
  if !local_origin(req, address) {
    return reply(req, conn, 403, LocalOnly)
  }
  if req.headers.get("Content-Type") != Some("application/json") {
    return respond(conn, req.path, invalid_selection())
  }
  let result = match selection(conn) {
    Some(choice) => batch(hub, choice, locale(req))
    None => invalid_selection()
  }
  respond(conn, req.path, result)
}
