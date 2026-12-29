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
  let result = match selection(conn) {
    Some(choice) => batch(hub, choice, locale(req))
    None => invalid_selection()
  }
  respond(conn, req.path, result, revision~)
}
