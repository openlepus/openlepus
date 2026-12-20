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
/// Keep the host demo self-contained for local development.
pub async fn run(sample : async () -> @model.SystemStatus) -> Unit {
  run_with(
    sample,
    guest=false,
    html=@utf8.encode(@pages.Host.html()),
    html_en=@utf8.encode(@pages.Host.html(lang=En)),
    css=@utf8.encode(@pages.dashboard_css()),
  )
}

///|
/// The guest links only the asset selector, not the HTML and CSS builders.
pub async fn run_guest(sample : async () -> @model.SystemStatus) -> Unit {
  @router.prepare_lan_services() |> ignore
  let profile : @pages.Profile = if @router.slot() is Some(_) {
    System
  } else if @router.is_router() {
    Router
  } else {
    Guest
  }
  run_with(
    sample,
    guest=true,
    html=@fs.read_binary("/www/" + profile.filename(ZhCN)),
    html_en=@fs.read_binary("/www/" + profile.filename(En)),
    css=@fs.read_binary("/www/style.css"),
  )
}

///|
async fn run_with(
  sample : async () -> @model.SystemStatus,
  guest~ : Bool,
  html~ : Bytes,
  html_en~ : Bytes,
  css~ : Bytes,
) -> Unit {
  let number = port(@env.get_env_var("OPENLEPUS_PORT").unwrap_or("8787"))
  let root = if guest { "/www" } else { "apps/dashboard/public" }
  let wasm = if guest { "/www/web.wasm" } else { @artifacts.dashboard_wasm() }
  let assets : Assets = {
    html,
    html_en,
    transfer: @fs.read_binary(root + @assets.TRANSFER_PATH),
    loader: @fs.read_binary(root + "/bridge.js"),
    css,
    gateway: @fs.read_binary(root + "/gateway.webp"),
    mark: @fs.read_binary(root + @assets.MARK_PATH),
    icons: @fs.read_binary(root + "/icons.svg"),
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
const WATCH_RETRY_MS = 50

///|
const WATCH_RETRY_MAX_MS = 5000

///|
/// Periodic reads continue during a temporary failure of the file watcher.
async fn forward_network_events(hub : @feed.Hub) -> Unit {
  observe_network(
    (changed, ready) => @router.watch(changed, ready~),
    () => hub.network_changed(),
    ms => @async.sleep(ms),
  )
}

///|
async fn watch_history(changed : () -> Unit) -> Unit {
  guard @router.is_router() else { return }
  // Read again once the watcher is installed to cover the opening race.
  observe_network(
    (notify, _) => @journal.watch(notify, ready=changed),
    changed,
    ms => @async.sleep(ms),
  )
}

///|
async fn read_window(writer : @model.JournalWriter) -> @model.JournalWindow? {
  @async.with_timeout(200, () => @journal.read(writer)) catch {
    err if @async.is_being_cancelled() => raise err
    _ => None
  }
}

///|
async fn read_history() -> @model.Journal? {
  guard @router.is_router() else { return None }
  let manager = read_window(Manager)
  let network = read_window(Network)
  if (manager is None && network is None) ||
    (manager is Some(a) && network is Some(b) && a.boot != b.boot) {
    None
  } else {
    Some({ network, manager, })
  }
}

///|
async fn observe_network(
  watch : async (() -> Unit, () -> Unit) -> Unit,
  refresh : () -> Unit,
  sleep : async (Int32) -> Unit,
) -> Unit {
  let mut warned = false
  let mut delay = WATCH_RETRY_MS
  for ;; {
    watch(
      () => {
        warned = false
        delay = WATCH_RETRY_MS
        refresh()
      },
      () => if warned { refresh() },
    ) catch {
      err if @async.is_being_cancelled() => raise err
      _ =>
        if !warned {
          println("router events unavailable, using periodic snapshots")
          warned = true
          refresh()
        }
    }
    sleep(delay)
    delay = (delay * 2).min(WATCH_RETRY_MAX_MS)
  }
}

///|
async fn serve(
  server : @http.Server,
  assets : Assets,
  sample : async () -> @model.SystemStatus,
) -> Unit {
  let hub = @feed.Hub(
    sample,
    network=@router.snapshot,
    network_generation=@router.lease_generation,
    history=read_history,
    watch_history~,
  )
  if @router.is_router() && @router.restarting() {
    hub.publish_maintenance(Restarting)
  }
  let address = server.local_addr()
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => hub.run())
    if @router.is_router() {
      group.spawn_bg(no_wait=true, @operations.serve_history)
      group.spawn_bg(no_wait=true, () => forward_network_events(hub))
    }
    server.run_forever(allow_failure=true, max_connections=64) <| ((req, conn) => {
      let verb : @routes.Verb = match req.meth {
        Get => Get
        Post => Post
        _ => Other
      }
      match @routes.dashboard(verb, req.path) {
        MethodNotAllowed => reply(req, conn, 405, Method)
        Submit => {
          guard @router.is_router() &&
            @model.AdminAction::parse(req.path) is Some(action) else {
            return reply(req, conn, 405, Method)
          }
          match action {
            System(operation) => {
              guard @router.slot() is Some(_) else {
                return reply(req, conn, 405, Method)
              }
              update(req, conn, address, operation, stage => {
                hub.publish_maintenance(stage)
              }) catch {
                err => {
                  println("update error: \{err}")
                  reply(req, conn, 500, UpdateFailed)
                }
              }
            }
            Configure(kind, operation) => {
              if @router.changes_blocked() {
                return reply(req, conn, 409, UpdatePending)
              }
              configuration(req, conn, address, kind, operation, () => {
                hub.network_changed()
              }) catch {
                _ => reply(req, conn, 500, SettingsFailed)
              }
            }
          }
        }
        Home => {
          let lang = locale(req)
          conn.send_response(200, "OK", extra_headers={
            "Content-Type": "text/html; charset=utf-8",
            "Content-Language": lang.tag(),
            "Vary": "Cookie, Accept-Language",
            "Cache-Control": "no-cache",
          })
          conn.write(if lang == En { assets.html_en } else { assets.html })
        }
        Transfer => asset(conn, script_type, assets.transfer)
        Mark => asset(conn, @assets.WEBP, assets.mark)
        OtherGet =>
          match req.path {
            @model.WS_PATH => stream(req, conn, address, hub)
            @model.SYSTEM_PATH => {
              let body = sample().encode() catch {
                _ => {
                  reply(req, conn, 503, Unavailable)
                  return
                }
              }
              conn.send_response(200, "OK", extra_headers={
                "Content-Type": "application/json",
                "Cache-Control": "no-store",
              })
              conn.text.write(body)
            }
            "/bridge.js" => asset(conn, script_type, assets.loader)
            "/style.css" => asset(conn, "text/css; charset=utf-8", assets.css)
            "/gateway.webp" => asset(conn, @assets.WEBP, assets.gateway)
            "/icons.svg" => asset(conn, "image/svg+xml", assets.icons)
            "/web.wasm" => asset(conn, "application/wasm", assets.wasm)
            _ => reply(req, conn, 404, NotFound)
          }
      }
    })
  })
}

///|
let script_type : String = @assets.JAVASCRIPT + "; charset=utf-8"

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
