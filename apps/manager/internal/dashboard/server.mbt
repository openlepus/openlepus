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
/// The device never needs to link the demo HTTP server.
pub async fn run_device(sample : async () -> @model.SystemStatus) -> Unit {
  guard @router.is_router() else { fail("missing router context") }
  @router.prepare_lan_services() |> ignore
  let profile : @profiles.Profile = if @router.slot() is Some(_) {
    System
  } else if @router.direct_tf() {
    Tf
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
    root="apps/dashboard/public",
    profile=Host,
    scripts=@artifacts.path("pages"),
    html=@fs.read_binary(
      @artifacts.path("pages/" + @profiles.Host.filename(ZhCN)),
    ),
    html_en=@fs.read_binary(
      @artifacts.path("pages/" + @profiles.Host.filename(En)),
    ),
    css=@fs.read_binary(@artifacts.path("pages/style.css")),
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
  @stdio.stdout.text.write("OpenLepus Router  http://\{server.local_addr()}/\n")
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
  let revision = @artifacts.revision(assets.html)
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => hub.run())
    server.run_forever(allow_failure=true, max_connections=64) <| ((req, conn) => {
      if req.path == @model.EVENTS_PATH {
        return local_events(req, conn, server.local_addr(), hub, revision)
      }
      if req.meth != Get {
        return reply(req, conn, 405, Method)
      }
      let result = page(
        assets,
        sample,
        req.path,
        locale(req),
        gzip=@encoding.accepts_gzip(
          req.headers.get("Accept-Encoding").unwrap_or(""),
        ),
      )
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
async fn respond(
  conn : @http.ServerConnection,
  path : String,
  result : ResultBody,
  revision~ : String = "",
) -> Unit {
  let head = result.head
  let headers : Map[@http.CaseInsensitiveString, String] = {
    "Content-Type": head.mime,
    "Cache-Control": if head.status == 200 && path.has_prefix("/assets/") {
      "private, max-age=31536000, immutable"
    } else {
      "no-store"
    },
  }
  if !revision.is_empty() {
    headers["X-OpenLepus-UI"] = revision
  }
  if !head.lang.is_empty() {
    headers["Content-Language"] = head.lang
    headers["Vary"] = "Cookie, Accept-Language"
  }
  if head.gzip {
    headers["Content-Encoding"] = "gzip"
  }
  if head.status == 200 {
    headers["Vary"] = if head.lang.is_empty() {
      "Accept-Encoding"
    } else {
      "Cookie, Accept-Language, Accept-Encoding"
    }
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
