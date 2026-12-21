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
async fn load_assets(
  guest~ : Bool,
  html~ : Bytes,
  html_en~ : Bytes,
  css~ : Bytes,
) -> Assets {
  let root = if guest { "/www" } else { "apps/dashboard/public" }
  let wasm = if guest { "/www/web.wasm" } else { @artifacts.dashboard_wasm() }
  {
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
}

///|
async fn guest_assets(profile : @pages.Profile) -> Assets {
  load_assets(
    guest=true,
    html=@fs.read_binary("/www/" + profile.filename(ZhCN)),
    html_en=@fs.read_binary("/www/" + profile.filename(En)),
    css=@fs.read_binary("/www/style.css"),
  )
}

///|
/// The device never needs to link the demo HTTP server.
pub async fn run_device(sample : async () -> @model.SystemStatus) -> Unit {
  guard @router.is_router() else { fail("missing router context") }
  @router.prepare_lan_services() |> ignore
  let profile : @pages.Profile = if @router.slot() is Some(_) {
    System
  } else {
    Router
  }
  run_router(guest_assets(profile), sample)
}

///|
pub async fn run_guest(sample : async () -> @model.SystemStatus) -> Unit {
  if @router.is_router() {
    return run_device(sample)
  }
  run_demo(guest_assets(Guest), sample, guest=true)
}

///|
pub async fn run(sample : async () -> @model.SystemStatus) -> Unit {
  let assets = load_assets(
    guest=false,
    html=@utf8.encode(@pages.Host.html()),
    html_en=@utf8.encode(@pages.Host.html(lang=En)),
    css=@utf8.encode(@pages.dashboard_css()),
  )
  run_demo(assets, sample, guest=false)
}

///|
async fn run_demo(
  assets : Assets,
  sample : async () -> @model.SystemStatus,
  guest~ : Bool,
) -> Unit {
  let number = port(@env.get_env_var("OPENLEPUS_PORT").unwrap_or("8787"))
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
  let hub = new_hub(sample)
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => hub.run())
    server.run_forever(allow_failure=true, max_connections=64) <| ((req, conn) => {
      if req.path == @model.EVENTS_PATH {
        return local_events(req, conn, server.local_addr(), hub)
      }
      if req.meth != Get {
        return reply(req, conn, 405, Method)
      }
      if req.path == @model.WS_PATH {
        return stream(req, conn, server.local_addr(), hub)
      }
      let result = page(assets, sample, req.path, locale(req))
      respond(conn, req.path, result)
    })
  })
}

///|
fn new_hub(sample : async () -> @model.SystemStatus) -> @feed.Hub {
  @feed.Hub(
    sample,
    network=@router.snapshot,
    network_generation=@router.lease_generation,
    history=read_history,
    watch_history~,
  )
}

///|
priv struct ResultBody {
  head : @protocol.Answer
  body : Bytes
}

///|
fn asset(mime : String, body : Bytes, lang~ : String = "") -> ResultBody {
  { head: @protocol.Answer::new(200, body.length(), mime~, lang~), body, }
}

///|
async fn page(
  assets : Assets,
  sample : async () -> @model.SystemStatus,
  path : String,
  lang : @ui.Locale,
) -> ResultBody {
  let script = @assets.JAVASCRIPT + "; charset=utf-8"
  match @routes.dashboard(Get, path) {
    Home =>
      asset(
        "text/html; charset=utf-8",
        if lang == En {
          assets.html_en
        } else {
          assets.html
        },
        lang=lang.tag(),
      )
    Transfer => asset(script, assets.transfer)
    Mark => asset(@assets.WEBP, assets.mark)
    _ =>
      match path {
        @model.SYSTEM_PATH => {
          let body = sample().encode() catch {
            err if @async.is_being_cancelled() => raise err
            _ => return message(lang, 503, Unavailable)
          }
          asset("application/json", @utf8.encode(body))
        }
        "/bridge.js" => asset(script, assets.loader)
        "/style.css" => asset("text/css; charset=utf-8", assets.css)
        "/gateway.webp" => asset(@assets.WEBP, assets.gateway)
        "/icons.svg" => asset("image/svg+xml", assets.icons)
        "/web.wasm" => asset("application/wasm", assets.wasm)
        _ => message(lang, 404, NotFound)
      }
  }
}

///|
async fn respond(
  conn : @http.ServerConnection,
  path : String,
  result : ResultBody,
) -> Unit {
  let head = result.head
  let headers : Map[@http.CaseInsensitiveString, String] = {
    "Content-Type": head.mime,
    "Cache-Control": if head.code.is_empty() &&
      path != @model.SYSTEM_PATH &&
      path != @model.EVENTS_PATH {
      "no-cache"
    } else {
      "no-store"
    },
  }
  if !head.lang.is_empty() {
    headers["Content-Language"] = head.lang
    headers["Vary"] = "Cookie, Accept-Language"
  }
  if !head.code.is_empty() {
    headers["X-OpenLepus-Code"] = head.code
    headers["X-OpenLepus-Params"] = head.params
  }
  if !head.operation.is_empty() {
    headers["X-OpenLepus-Operation"] = head.operation
  }
  if head.status == 405 {
    headers["Allow"] = if path == @model.EVENTS_PATH { "POST" } else { "GET" }
  }
  conn.send_response(
    head.status,
    if head.status == 200 {
      "OK"
    } else {
      "Request rejected"
    },
    extra_headers=headers,
  )
  conn.write(result.body)
}

///|
async fn reply(
  req : @http.RequestHeader,
  conn : @http.ServerConnection,
  status : Int32,
  key : @ui.Message,
) -> Unit {
  respond(conn, req.path, message(locale(req), status, key))
}
