///|
priv struct Assets {
  html : Bytes
  html_en : Bytes
  transfer : Bytes
  loader : Bytes
  css : Bytes
  gateway : Bytes
  mark : Bytes
  icons : Bytes
  wasm : Bytes
}

///|
fn port(value : String) -> UInt16 raise {
  guard !value.is_empty() && value.iter().all(c => c.is_ascii_digit()) else {
    raise Failure("OPENLEPUS_PORT must be a decimal port number")
  }
  let n = @string.parse_int(value, radix=10)
  guard n >= 0 && n <= 65535 else {
    raise Failure("OPENLEPUS_PORT must be 0 to 65535")
  }
  n.to_uint16()
}

///|
fn bind_ip(guest : Bool) -> String {
  if guest {
    "10.0.2.15"
  } else {
    "127.0.0.1"
  }
}

///|
async fn listen(number : UInt16, guest~ : Bool = false) -> @http.Server {
  @http.Server(
    @socket.Addr(@socket.IpAddr(bind_ip(guest)), number),
    reuse_addr=true,
  )
}

///|
/// Only the diskless guest entry point selects the VirtIO interface.
pub async fn run(
  sample : async () -> @model.SystemStatus,
  guest~ : Bool = false,
) -> Unit {
  let number = port(@env.get_env_var("OPENLEPUS_PORT").unwrap_or("8787"))
  let root = if guest { "/www/" } else { "apps/dashboard/public/" }
  let wasm = if guest {
    "/www/web.wasm"
  } else {
    "_build/wasm-gc/debug/build/openlepus/dashboard/dashboard.wasm"
  }
  let assets : Assets = {
    html: @utf8.encode(dashboard_html(guest)),
    html_en: @utf8.encode(dashboard_html(guest, lang=En)),
    transfer: @fs.read_binary(root + "transfer.js"),
    loader: @fs.read_binary(root + "bridge.js"),
    css: @utf8.encode(dashboard_css()),
    gateway: @fs.read_binary(root + "gateway.webp"),
    mark: @fs.read_binary(root + "mark.webp"),
    icons: @fs.read_binary(root + "icons.svg"),
    wasm: @fs.read_binary(wasm),
  }
  let server = listen(
    number,
    guest=guest && @env.get_env_var("OPENLEPUS_ROLE") is None,
  )
  defer server.close()
  @stdio.stdout.text.write("OpenLepus OS  http://\{server.local_addr()}/\n")
  serve(server, assets, sample)
}

///|
async fn serve(
  server : @http.Server,
  assets : Assets,
  sample : async () -> @model.SystemStatus,
) -> Unit {
  let hub = @feed.Hub(sample, network=network_status)
  let address = server.local_addr()
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => hub.run())
    server.run_forever(allow_failure=true, max_connections=64) <| ((req, conn) => {
      if req.meth == Post &&
        (
          req.path == "/api/v1/reset" ||
          req.path == "/api/v1/update" ||
          req.path == "/api/v1/update/confirm"
        ) &&
        slot() is Some(current) {
        update(req, conn, address, current) catch {
          err => {
            println("update error: \{err}")
            reply(req, conn, 500, "update_failed")
          }
        }
        return
      }
      if req.meth == Post &&
        @env.get_env_var("OPENLEPUS_ROLE") == Some("router") &&
        (
          req.path == "/api/v1/config" ||
          req.path == "/api/v1/confirm" ||
          req.path == "/api/v1/wireless" ||
          req.path == "/api/v1/wireless/confirm"
        ) {
        if slot() == Some("R") || trial_boot() || @fs.exists("/run/restarting") {
          return reply(req, conn, 409, "update_pending")
        }
        configuration(req, conn, address) catch {
          _ => reply(req, conn, 500, "settings_failed")
        }
        return
      }
      if req.meth != Get {
        reply(req, conn, 405, "method")
        return
      }
      match req.path {
        @model.WS_PATH => stream(req, conn, address, hub)
        @model.SYSTEM_PATH => {
          let body = sample().encode() catch {
            _ => {
              reply(req, conn, 503, "unavailable")
              return
            }
          }
          conn.send_response(200, "OK", extra_headers={
            "Content-Type": "application/json",
            "Cache-Control": "no-store",
          })
          conn.text.write(body)
        }
        "/" => {
          let lang = locale(req)
          conn.send_response(200, "OK", extra_headers={
            "Content-Type": "text/html; charset=utf-8",
            "Content-Language": lang.tag(),
            "Vary": "Cookie, Accept-Language",
            "Cache-Control": "no-cache",
          })
          conn.write(if lang == En { assets.html_en } else { assets.html })
        }
        "/transfer.js" =>
          asset(conn, "text/javascript; charset=utf-8", assets.transfer)
        "/bridge.js" =>
          asset(conn, "text/javascript; charset=utf-8", assets.loader)
        "/style.css" => asset(conn, "text/css; charset=utf-8", assets.css)
        "/gateway.webp" => asset(conn, "image/webp", assets.gateway)
        "/mark.webp" => asset(conn, "image/webp", assets.mark)
        "/icons.svg" => asset(conn, "image/svg+xml", assets.icons)
        "/web.wasm" => asset(conn, "application/wasm", assets.wasm)
        _ => reply(req, conn, 404, "not_found")
      }
    })
  })
}

///|
async fn asset(
  conn : @http.ServerConnection,
  mime : String,
  body : Bytes,
) -> Unit {
  conn.send_response(200, "OK", extra_headers={
    "Content-Type": mime,
    "Cache-Control": "no-cache",
  })
  conn.write(body)
}
