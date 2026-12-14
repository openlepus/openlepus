///|
fn text(id : String, value : String) -> Unit = "browser" "text"

///|
fn attr(id : String, key : String, value : String) -> Unit = "browser" "attr"

///|
fn bind(hide : FuncRef[() -> Unit], restore : FuncRef[() -> Unit]) -> Unit = "browser" "bind"

///|
fn open_socket(
  path : String,
  id : Int32,
  opened : FuncRef[(Int32) -> Unit],
  received : FuncRef[(Int32, String) -> Unit],
  closed : FuncRef[(Int32) -> Unit],
) -> Unit = "browser" "open"

///|
fn close_socket() -> Unit = "browser" "close"

///|
fn send(message : String) -> Unit = "browser" "send"

///|
fn schedule(
  name : String,
  token : Int32,
  ms : Int32,
  cb : FuncRef[(Int32) -> Unit],
) -> Unit = "browser" "schedule"

///|
let topics : Array[@model.Topic] = [Hostname, Uptime, Memory]

///|
// Wasm FuncRef callbacks cannot capture locals. Initialize this page's
// client before registering any browser events.
let active : Ref[@subscription.Client?] = { val: None, }

///|
fn client() -> @subscription.Client {
  active.val.unwrap()
}

///|
let has_reading : Ref[Bool] = { val: false, }

///|
fn status(state : String, message : String) -> Unit {
  attr("status", "data-state", state)
  text("feedback", message)
}

///|
fn display(sample : @model.SystemStatus) -> Unit {
  let total = sample.memory_total_bytes
  let available = sample.memory_available_bytes
  let used = total - available
  text("hostname", sample.hostname)
  enable("copy")
  text("uptime", duration(sample.uptime_seconds))
  attr("uptime", "data-seconds", sample.uptime_seconds.to_string())
  text("total", memory(total))
  attr("total", "data-bytes", total.to_string())
  text("available", memory(available))
  attr("available", "data-bytes", available.to_string())
  text("used", memory(used))
  if total > 0UL {
    let rate = used.to_double() / total.to_double() * 100.0
    attr("bar", "stroke-dasharray", "\{rate} 100")
    text("percent", "\{(rate + 0.5).to_int()}%")
  } else {
    attr("bar", "stroke-dasharray", "0 100")
    text("percent", "—")
  }
  let now = clock_ms()
  text("updated", tr("updated", params={ "time": local_time(now) }))
  chart.history.record(now.to_int64(), sample)
  chart.render()
}

///|
fn apply(effect : @subscription.Effect) -> Unit {
  match effect {
    Open(id) =>
      open_socket(
        @model.WS_PATH,
        id,
        id => client().opened(id),
        (id, text) => client().message(id, text),
        id => client().disconnected(id),
      )
    Close => close_socket()
    Send(message) => send(message)
    SetTimer(token, ms) =>
      schedule("subscription", token, ms, t => client().timeout(t))
    Changed(sample) =>
      if sample
        is Some(
          {
            hostname: Some(hostname),
            uptime_seconds: Some(uptime_seconds),
            memory: Some(mem),
            network,
          },
        ) {
        if network is Some(net) {
          display_network(net, uptime_seconds)
        }
        display({
          hostname,
          uptime_seconds,
          memory_total_bytes: mem.total_bytes,
          memory_available_bytes: mem.available_bytes,
        })
        has_reading.val = true
        status("fresh", "")
      } else {
        chart.history.interrupt()
        if has_reading.val {
          status("stale", tr("stale"))
        } else {
          status("unavailable", tr("retry"))
        }
      }
  }
}

///|
fn language() -> String = "browser" "language"

///|
let locale : Ref[@model.Locale] = { val: ZhCN, }

///|
fn tr(key : String, params~ : Map[String, String] = {}) -> String {
  locale.val.text(key, params~)
}

///|
fn main {
  locale.val = @model.negotiate(language())
  if has("wan-link") {
    bind_settings()
    bind_wireless()
    topics.push(Network)
  }
  active.val = Some(@subscription.Client::new(apply))
  bind_controls()
  bind_plot(seconds => chart.select(seconds), x => chart.inspect_at(x), key => {
    plot_key(key)
  })
  bind(() => client().unsubscribe(topics), () => {
    apply(Changed(None))
    client().subscribe(topics)
  })
  status("loading", tr("reading"))
  client().subscribe(topics)
}

///|
fn has(id : String) -> Bool = "browser" "has"

///|
fn display_network(net : @model.NetworkSample, uptime : UInt64) -> Unit {
  update_settings(net, uptime)
  display_wireless(net.wireless, uptime)
  if has("update-toggle") {
    display_update(net, uptime)
  }
  text("wan-link", if net.online { tr("online") } else { tr("offline") })
  attr("wan-link", "data-state", if net.online { "up" } else { "down" })
  for (name, port) in [("wan", net.wan), ("lan", net.lan)] {
    text(name + "-ip", port.address)
    text(
      name + "-flow",
      tr("traffic", params={
        "rx": memory(count(port.rx)),
        "tx": memory(count(port.tx)),
      }),
    )
  }
  let devices = net.leases.map(l => {
    tr("lease", params={
      "name": if l.name == "" {
        tr("unknown")
      } else {
        l.name
      },
      "address": l.address,
      "mac": l.mac,
      "time": duration(count(l.expires).max(uptime) - uptime),
    })
  })
  text(
    "leases",
    if devices.is_empty() {
      tr("no_leases")
    } else {
      devices.join("\n")
    },
  )
}

///|
fn count(value : String) -> UInt64 {
  @string.parse_uint64(value, radix=10) catch {
    _ => 0UL
  }
}
