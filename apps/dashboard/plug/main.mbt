///|
/// The firmware publishes integer byte counters. Use JS numbers so that
/// sample differences do not wrap at the 32-bit boundary.
#external
type Snapshot

///|
extern "js" fn Snapshot::number(self : Snapshot, key : String) -> Double =
  #|(h,k) => h[k]

///|
extern "js" fn Snapshot::label(self : Snapshot, key : String) -> String =
  #|(h,k) => h[k]

///|
extern "js" fn Snapshot::counter(
  self : Snapshot,
  key : String,
  link : Int32,
) -> Double =
  #|(h,k,i) => h[k][i]

///|
extern "js" fn Snapshot::guest(self : Snapshot) -> Bool =
  #|h => h.guest

///|
extern "js" fn read_snapshot(
  initial : Bool,
  ok : (Snapshot) -> Unit,
  failed : () -> Unit,
) -> Unit =
  #|(initial,ok,failed) => fetch('/hardware',{cache:'no-store',signal:AbortSignal.timeout(4000)})
  #| .then(r => r.ok ? r.json() : Promise.reject())
  #| .then(async h => {
  #|   if(!Number.isSafeInteger(h?.ms)||!Array.isArray(h.rx)||!Array.isArray(h.tx))throw Error()
  #|   const details=document.getElementById('lease-details')
  #|   if(details && (initial || details.open)) {
  #|     h.pool=null
  #|     try {
  #|       const r=await fetch('/leases',{signal:AbortSignal.timeout(2000)})
  #|       const pool=r.ok ? await r.json() : null
  #|       const rows=pool?.rows
  #|       if([pool?.first,pool?.last,pool?.mask,pool?.gateway,pool?.dns].every(v=>typeof v==="string") &&
  #|         Number.isInteger(pool.lease_s) && Array.isArray(rows) && rows.length<=4 && rows.every(l=>
  #|         typeof l?.ip==='string' && typeof l.mac==='string' &&
  #|         typeof l.name_hex==='string' && Number.isInteger(l.left_s) && l.left_s>0))
  #|         h.pool=pool
  #|     } catch {}
  #|   }
  #|   return h
  #| }).then(ok).catch(failed)

///|
extern "js" fn decimal(value : Double) -> String =
  #|n => n.toFixed(1)

///|
extern "js" fn local_time() -> String =
  #|() => new Date().toLocaleTimeString()

///|
extern "js" fn chinese() -> Bool =
  #|() => (localStorage.lang || navigator.language).startsWith('zh')

///|
extern "js" fn preferences(change : () -> Unit) -> Unit =
  #|change => {
  #|  const theme = document.getElementById('theme')
  #|  function apply(value) {
  #|    document.documentElement.dataset.theme = value
  #|    theme.setAttribute('aria-pressed', value === 'dark')
  #|  }
  #|  apply(localStorage.theme || (matchMedia('(prefers-color-scheme:dark)').matches ? 'dark' : 'light'))
  #|  theme.onclick = () => apply(localStorage.theme = document.documentElement.dataset.theme === 'dark' ? 'light' : 'dark')
  #|  document.getElementById('language').onclick = change
  #|}

///|
let zh : Ref[Bool] = Ref(false)

///|
fn t(en : String, cn : String) -> String {
  if zh.val {
    cn
  } else {
    en
  }
}

///|
let latest : Ref[Snapshot?] = Ref(None)

///|
fn change_language() -> Unit {
  let next = t("zh-CN", "en")
  if @browser.swap_language(next, "ltr") {
    zh.val = !zh.val
    save_language(next)
    let (s, c, b) = current.val
    paint_relay(s, c, b)
    if latest.val is Some(h) {
      display(h)
    }
    if history.is_empty() {
      @browser.set_text(
        "traffic-empty",
        t("Waiting for samples", "等待采样"),
      )
    } else {
      draw(selected_sample.val)
    }
  }
}

///|
extern "js" fn save_language(next : String) -> Unit =
  #|next => localStorage.lang=next

///|
extern "js" fn titles(traffic : String, platform : String) -> Unit =
  #|(traffic,platform) => {
  #| document.getElementById('traffic-title').lastChild.textContent = traffic
  #| document.querySelector('.system-info>p').textContent = platform
  #|}

///|
fn kib(n : Double) -> String {
  decimal(n / 1024.0) + " KiB"
}

///|
fn pad(n : Int32) -> String {
  (if n < 10 { "0" } else { "" }) + n.to_string()
}

///|
extern "js" fn meter_visible(enabled : Bool) -> Unit =
  #|enabled => {document.getElementById('meter').hidden = !enabled}

///|
extern "js" fn reading(value : Double, digits : Int32) -> String =
  #|(n,d) => (n/1000).toFixed(d)

///|
fn clear_meter() -> Unit {
  for key in ["mw", "mv", "ma", "mwh"] {
    @browser.set_text(key, "—")
  }
}

///|
fn display(h : Snapshot) -> Unit {
  meter_visible(h.number("meter") == 1.0)
  if h.number("fresh") == 1.0 {
    @browser.set_text("mw", reading(h.number("mw"), 2) + " W")
    @browser.set_text("mv", reading(h.number("mv"), 1) + " V")
    @browser.set_text("ma", reading(h.number("ma"), 3) + " A")
    @browser.set_text("mwh", reading(h.number("mwh"), 3) + " Wh")
  } else {
    clear_meter()
  }
  if h.number("guarded") == 1.0 {
    @browser.set_text(
      "relay-kind",
      if h.guest() {
        t("Mock relay", "模拟继电器")
      } else {
        t("Live output · GPIO6", "真实输出 · GPIO6")
      },
    )
    @browser.set_attr("cycle", "hidden", "hidden")
  }
  let sta = h.number("profile") == 0.0
  let setup = h.number("profile") == 1.0
  let dual = h.number("profile") == 3.0
  let lab = !sta && !setup && !dual
  let up = if sta || dual {
    h.label("ip") != "0.0.0.0"
  } else {
    h.number("wan") == 1.0
  }
  warn(
    ".ui-port:has(#wan-ip) h2",
    if !up && !setup {
      t("No WAN address", "WAN 未获取地址")
    } else {
      ""
    },
  )
  warn(
    "#lease-details > summary",
    if row_count(h) == -1 {
      t("Lease table unavailable", "无法读取租约")
    } else if h.number("leases") >= 4.0 {
      t("Address pool full", "地址池已满")
    } else {
      ""
    },
  )
  warn(
    "details:has(#mdns) > summary",
    if h.number("mdns") == 3.0 {
      t("mDNS name conflict", "mDNS 名称冲突")
    } else {
      ""
    },
  )
  let off = t("Off", "已关闭")
  let total = h.number("heap_bytes")
  let used = total - h.number("free_bytes")
  let time = h.number("uptime_s").to_int()
  let arch = if h.label("arch") == "riscv" { "RISC-V" } else { h.label("arch") }
  @browser.set_text(
    "processor",
    arch +
    " · " +
    h.number("cores").to_int().to_string() +
    t(" core", " 核") +
    " · " +
    (h.number("cpu_hz") / 1000000.0).to_int().to_string() +
    " MHz",
  )
  let chip = match h.label("chip") {
    "esp32c3" => "ESP32-C3"
    "esp32c2" => "ESP32-C2"
    name => name
  }
  @browser.set_text(
    "hardware-info",
    chip + (if h.guest() { " · QEMU" } else { "" }),
  )
  @browser.set_text("kernel-info", "FreeRTOS " + h.label("kernel"))
  @browser.set_text("idf", h.label("idf"))
  let flash = h.number("flash_bytes")
  @browser.set_text(
    "flash",
    if flash > 0.0 {
      (flash / 1048576.0).to_int().to_string() +
      " MiB" +
      (if h.guest() { t(" virtual", " 虚拟") } else { "" })
    } else {
      "—"
    },
  )
  @browser.set_text(
    "uptime",
    pad(time / 3600) + ":" + pad(time / 60 % 60) + ":" + pad(time % 60),
  )
  @browser.set_text("used", kib(used))
  @browser.set_text("total", kib(total))
  let percent = (used * 100.0 / total + 0.5).to_int()
  @browser.set_text("percent", percent.to_string() + "%")
  @browser.progress("bar", percent)
  @browser.set_text("available", kib(h.number("free_bytes")))
  @browser.set_text("low", kib(h.number("low_bytes")))
  @browser.set_text("largest", kib(h.number("largest_bytes")))
  @browser.set_text(
    "iface",
    if !h.guest() {
      "Wi-Fi"
    } else if sta {
      "OpenETH"
    } else {
      t("Virtual IP links", "虚拟 IP 链路")
    },
  )
  @browser.set_text(
    "profile",
    if dual {
      "AP + STA"
    } else if sta {
      "STA"
    } else if setup {
      t("Setup AP", "配网 AP")
    } else {
      t("Router lab", "实验路由")
    },
  )
  @browser.set_text("management", station_value(h, "ip"))
  @browser.set_text("gateway", station_value(h, "gateway"))
  fn flow(i : Int32) {
    t("RX ", "接收 ") +
    kib(h.counter("rx", i)) +
    t(" · TX ", " · 发送 ") +
    kib(h.counter("tx", i))
  }
  if setup {
    @browser.set_text(
      "lan-link",
      if h.guest() {
        t("Virtual", "虚拟接口")
      } else {
        "WLAN AP"
      },
    )
    @browser.set_text("lan-ip", "192.0.2.1")
    @browser.set_text("lan-flow", flow(if h.guest() { 1 } else { 0 }))
  } else {
    @browser.set_text(
      "wan-link",
      if up {
        t("Connected", "已连接")
      } else {
        t("No address", "未获取地址")
      },
    )
    @browser.set_text(
      "wan-ip",
      if !up {
        "—"
      } else if sta || dual {
        h.label("ip")
      } else {
        station_value(h, "wan_ip")
      },
    )
    @browser.set_text("wan-flow", flow(if lab { 2 } else { 0 }))
    if sta || dual {
      display_station(h)
    }
    display_client(h, up)
  }
  if dual {
    @browser.set_text("ap-ip", "192.0.2.1")
    @browser.set_text("ap-auth", "WPA2-PSK")
    @browser.set_text("hotspot", h.label("hotspot"))
    let limit = h.number("nat_max")
    warn(
      "summary:has(#nat-used)",
      if limit > 0.0 && h.number("nat_tcp") + h.number("nat_udp") >= limit {
        t("NAT table full", "NAT 连接表已满")
      } else {
        ""
      },
    )
    if limit > 0.0 {
      let tcp = h.number("nat_tcp").to_int()
      let udp = h.number("nat_udp").to_int()
      @browser.set_text(
        "nat-used",
        (tcp + udp).to_string() + " / " + limit.to_int().to_string(),
      )
      @browser.set_text("nat-tcp", tcp.to_string())
      @browser.set_text("nat-udp", udp.to_string())
      @browser.set_text(
        "nat-evicted",
        h.number("nat_evicted").to_int().to_string(),
      )
    } else {
      for id in ["nat-used", "nat-tcp", "nat-udp", "nat-evicted"] {
        @browser.set_text(id, "—")
      }
    }
  }
  if lab || dual {
    @browser.set_text(
      "lan-link",
      if dual {
        "WLAN AP"
      } else {
        t("Virtual", "虚拟链路")
      },
    )
    @browser.set_text("lan-ip", "192.0.2.1")
    @browser.set_text("lan-flow", flow(1))
  }
  @browser.set_text(
    "mdns",
    if h.number("mdns") == 2.0 {
      h.label("mdns_name") + " · " + t("Published", "已发布")
    } else if h.number("mdns") == 1.0 {
      t("Probing", "探测中")
    } else if h.number("mdns") == 3.0 {
      t("Name conflict", "名称冲突")
    } else {
      off
    },
  )

  if !sta {
    display_leases(h)
    @browser.set_text("record", "openlepus.plug → 192.0.2.1")
    @browser.set_text("answers", h.number("answers").to_int().to_string())
  }
  titles(
    if dual {
      t("STA traffic", "STA 流量")
    } else if sta {
      t("Device traffic", "本机流量")
    } else if setup {
      t("AP traffic", "AP 流量")
    } else {
      t("Virtual WAN traffic", "虚拟 WAN 流量")
    },
    "OpenLepus OS" +
    (if h.guest() {
      t(" · C2 heap model", " · C2 堆内存模型")
    } else {
      ""
    }),
  )
}

///|
/// Attach a warning to the visible heading even if the details are closed.
extern "js" fn warn(selector : String, reason : String) -> Unit =
  #|(selector,reason)=>{
  #| const node=document.querySelector(selector)
  #| if(!node)return
  #| if(reason){
  #|   node.setAttribute('aria-description',reason)
  #|   if(node.tagName==='H2')node.tabIndex=0
  #| }else{
  #|   node.removeAttribute('aria-description')
  #|   if(node.tagName==='H2')node.removeAttribute('tabindex')
  #| }
  #|}

///|
enum Samples {
  Starting
  Receiving(Double)
  Interrupted(Double?)
}

///|
fn Samples::last_ms(self : Samples) -> Double? {
  match self {
    Starting => None
    Receiving(ms) => Some(ms)
    Interrupted(ms) => ms
  }
}

///|
fn Samples::observe(self : Samples, ms : Double?) -> Samples {
  match ms {
    Some(now) if now >= 0.0 && ms != self.last_ms() => Receiving(now)
    _ => Interrupted(self.last_ms())
  }
}

///|
fn Samples::status(self : Samples, relay : Bool) -> String {
  match self {
    Starting => "loading"
    Interrupted(_) => "stale"
    Receiving(_) => if relay { "fresh" } else { "partial" }
  }
}

///|
let samples : Ref[Samples] = Ref(Starting)

///|
fn feed_status() -> Unit {
  let (_, connected, _) = current.val
  let waiting = samples.val is Starting
  @browser.set_attr("status", "data-state", samples.val.status(connected == 1))
  @browser.set_text(
    "feedback",
    if waiting {
      t("Connecting", "连接中")
    } else if samples.val is Interrupted(_) {
      t("Reconnecting", "重新连接中")
    } else if connected == 0 {
      t("Partial data", "数据不完整")
    } else {
      ""
    },
  )
  warn(
    "#power-panel h2",
    if connected == 0 && !waiting {
      t("Relay state unavailable", "无法读取继电器状态")
    } else if latest.val is Some(h) &&
      h.number("meter") == 1.0 &&
      h.number("fresh") != 1.0 {
      t("Meter data stale", "计量数据已过期")
    } else {
      ""
    },
  )
}

///|
fn poll() -> Unit {
  fn next() {
    ignore(@browser.timer(1000, poll))
  }
  fn failed() {
    if latest.val is Some(h) && h.number("profile") != 0.0 {
      clear_leases()
    }
    latest.val = None
    samples.val = samples.val.observe(None)
    for
      selector in [
        ".ui-port:has(#wan-ip) h2", "#lease-details > summary", "details:has(#mdns) > summary",
        "summary:has(#nat-used)",
      ] {
      warn(selector, "")
    }
    feed_status()
    clear_meter()
    reset_chart()
    reset()
    next()
  }
  read_snapshot(
    latest.val is None,
    h => {
      let observed = samples.val.observe(Some(h.number("ms")))
      if observed is Interrupted(_) {
        return failed()
      }
      display(h)
      sample(
        h,
        if h.number("profile") == 0.0 || !h.guest() {
          0
        } else if h.number("profile") == 1.0 {
          1
        } else {
          2
        },
      )
      update_meter(h)
      latest.val = Some(h)
      samples.val = observed
      @browser.set_text("updated", local_time())
      feed_status()
      next()
    },
    failed,
  )
}

///|
fn main {
  mount_power()
  preferences(change_language)
  if chinese() {
    change_language()
  }
  bind_plot()
  poll()
  bind_relay(paint_relay)
}

///|
let current : Ref[(Int32, Int32, Int32)] = Ref((0, 0, 0))

///|
fn paint_relay(s : Int32, c : Int32, b : Int32) -> Unit {
  current.val = (s, c, b)
  @browser.set_text(
    "relay-state",
    if c == 0 {
      t("Unknown", "未知")
    } else if s == 1 {
      t("On", "已开启")
    } else {
      t("Off", "已关闭")
    },
  )
  feed_status()
  @browser.set_attr(
    "toggle",
    "aria-checked",
    if c == 1 && s == 1 {
      "true"
    } else {
      "false"
    },
  )
  @browser.set_attr(
    "toggle",
    "title",
    if c == 0 {
      "—"
    } else if s == 1 {
      t("Turn off", "关闭")
    } else {
      t("Turn on", "开启")
    },
  )
  @browser.set_attr(
    "relay-state",
    "data-on",
    if s == 1 && c == 1 {
      "yes"
    } else {
      "no"
    },
  )
  for id in ["cycle", "toggle"] {
    @browser.set_disabled(id, c == 0 || b == 1)
  }
}
