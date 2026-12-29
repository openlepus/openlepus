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
  revision : String,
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
  guard selection(conn) is Some(choice) else {
    return respond(conn, req.path, invalid_selection())
  }
  let sub = @management.subscribe(hub, choice)
  defer sub.close()
  @async.with_timeout(5000, () => {
    conn.send_response(200, "OK", extra_headers={
      "Content-Type": @protocol.EVENT_STREAM,
      "Cache-Control": "no-store",
      "X-OpenLepus-UI": revision,
    })
    conn.flush_partial_data()
  })
  while true {
    let bytes = @utf8.encode(sub.next().encode())
    guard bytes.length() <= @protocol.MAX_EVENT else { fail("oversized event") }
    @async.with_timeout(5000, () => {
      conn.write(@protocol.event_data(bytes))
      conn.flush_partial_data()
    })
  }
}
