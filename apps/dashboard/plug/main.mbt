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
  ok : (Snapshot) -> Unit,
  failed : () -> Unit,
) -> Unit =
  #|(ok,failed) => fetch('/hardware',{signal:AbortSignal.timeout(4000)})
  #| .then(r => r.ok ? r.json() : Promise.reject())
  #| .then(ok,failed)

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
extern "js" fn preferences(next : String) -> Unit =
  #|next => {
  #|  const theme = document.getElementById('theme')
  #|  function apply(value) {
  #|    document.documentElement.dataset.theme = value
  #|    theme.setAttribute('aria-pressed', value === 'dark')
  #|  }
  #|  apply(localStorage.theme || (matchMedia('(prefers-color-scheme:dark)').matches ? 'dark' : 'light'))
  #|  theme.onclick = () => apply(localStorage.theme = document.documentElement.dataset.theme === 'dark' ? 'light' : 'dark')
  #|  document.getElementById('language').onclick = () => { localStorage.lang = next; location.reload() }
  #|}

///|
let zh : Bool = chinese()

///|
fn t(en : String, cn : String) -> String {
  if zh {
    cn
  } else {
    en
  }
}

///|
/// Only static labels enter these fragments. All snapshot data goes through
/// text nodes, including device names and firmware versions.
fn row(label : String, id : String) -> String {
  "<dt>" + label + "</dt><dd id=\"" + id + "\">—</dd>"
}

///|
fn section(icon : String, title : String, body : String) -> String {
  "<section class=\"ui-settings-panel\"><h2><svg width=\"20\" height=\"20\" class=\"ui-icon\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\"><use href=\"/icons.svg#" +
  icon +
  "\"/></svg>" +
  title +
  "</h2>" +
  body +
  "</section>"
}

///|
fn dl(body : String) -> String {
  "<dl>" + body + "</dl>"
}

///|
extern "js" fn mount(
  controls : String,
  details : String,
  heap : String,
  extras : String,
  processor : String,
  idf : String,
  help : String,
  rates : String,
) -> Unit =
  #|(controls,details,heap,extras,processor,idf,help,rates) => {
  #| const el = id => document.getElementById(id)
  #| document.querySelector('.controls').insertAdjacentHTML('beforeend',controls)
  #| document.querySelector('.network-details').innerHTML = details
  #| document.querySelector('.network .ui-evidence').remove()
  #| el('resources').open = true
  #| el('resources').querySelector('summary').firstChild.textContent = heap
  #| el('available').parentNode.insertAdjacentHTML('beforeend',extras)
  #| el('hostname').parentNode.previousElementSibling.textContent = processor
  #| el('copy').remove()
  #| el('kernel-info').insertAdjacentHTML('afterend',idf)
  #| const notes = el('help').querySelectorAll('p')
  #| notes[0].textContent = help
  #| notes[1].textContent = rates
  #|}

///|
fn layout() -> Unit {
  if zh {
    ignore(@browser.swap_language("zh-CN", "ltr"))
  }
  preferences(t("zh", "en"))
  let relay = "<div class=\"relay\"><div><strong id=\"relay-state\">—</strong><small id=\"relay-kind\">" +
    t("Mock relay", "模拟继电器") +
    "</small></div><button id=\"cycle\" disabled>" +
    t("Cycle for 1 s", "断电 1 秒后恢复") +
    "</button><button id=\"toggle\" disabled>—</button></div>" +
    "<dialog id=\"unlock\" aria-labelledby=\"pin-title\"><form id=\"pin-form\"><h2 id=\"pin-title\"></h2><p>" +
    t(
      "Enter the 6-digit PIN to unlock power controls on this page.", "输入 6 位 PIN，本页内再次操作无需验证。",
    ) +
    "</p><input id=\"pin\" aria-label=\"PIN\" inputmode=\"numeric\" pattern=\"[0-9]{6}\" maxlength=\"6\" required type=\"password\" autocomplete=\"off\" autofocus>" +
    "<div id=\"access\" role=\"alert\"></div><div class=\"pin-actions\"><button type=\"button\" id=\"cancel-pin\">" +
    t("Cancel", "取消") +
    "</button><button id=\"submit-pin\">" +
    t("Confirm", "确认") +
    "</button></div></form></dialog><small id=\"power-note\" role=\"status\"></small>"
  mount(
    section("activity", t("Power", "电源控制"), relay) +
    section(
      "wifi",
      t("Network", "网络"),
      dl(
        row(t("Interface", "接口"), "iface") +
        row(t("Profile", "工作模式"), "profile"),
      ),
    ),
    section(
      "shield-check",
      t("Network diagnostics", "网络诊断"),
      dl(
        row(t("Management IP", "管理地址"), "management") +
        row(t("Gateway", "网关"), "gateway"),
      ),
    ) +
    section(
      "globe",
      t("DNS service", "DNS 服务"),
      dl(
        row(t("Local record", "本地记录"), "record") +
        row(t("Replies generated", "已生成应答"), "answers"),
      ),
    ) +
    section(
      "monitor",
      t("DHCP leases", "DHCP 租约"),
      dl(
        row(t("Client", "客户端"), "client") +
        row(t("Address pool", "地址池"), "pool") +
        row(t("Active leases", "有效租约"), "leases"),
      ),
    ),
    t("Heap used", "堆内存已用"),
    row(t("Minimum since ready", "就绪后最低可用"), "low") +
    row(t("Largest free block", "最大连续空闲块"), "largest"),
    t("Processor", "处理器"),
    row("Flash", "flash") + row("ESP-IDF", "idf"),
    t(
      "STA counts this device only. Lab links exclude management traffic. Check the relay type before switching.",
      "STA 仅统计本机收发。实验链路不含管理流量。操作前请核对继电器类型。",
    ),
    t(
      "Rates use successive byte counters. Pause to inspect up to 60 seconds of samples.",
      "速率由相邻两次采样的字节差和时间差计算。暂停后可查看最近 60 秒内的样本。",
    ),
  )
}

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
fn display(h : Snapshot) -> Unit {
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
  let lab = !sta && !setup
  let up = if sta { h.label("ip") != "0.0.0.0" } else { h.number("wan") == 1.0 }
  let off = t("Off", "已关闭")
  let total = h.number("heap_bytes")
  let used = total - h.number("free_bytes")
  let time = h.number("uptime_s").to_int()
  let arch = if h.label("arch") == "riscv" { "RISC-V" } else { h.label("arch") }
  @browser.set_text(
    "hostname",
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
    if sta {
      "STA"
    } else if setup {
      t("Setup AP", "配网 AP")
    } else {
      t("Router lab", "实验路由")
    },
  )
  @browser.set_text("management", h.label("ip"))
  @browser.set_text(
    "gateway",
    if h.label("gateway") == "0.0.0.0" {
      "—"
    } else {
      h.label("gateway")
    },
  )
  fn flow(i : Int32) {
    t("RX ", "接收 ") +
    kib(h.counter("rx", i)) +
    t(" · TX ", " · 发送 ") +
    kib(h.counter("tx", i))
  }
  @browser.set_text(
    "wan-link",
    if setup {
      off
    } else if up {
      t("Connected", "已连接")
    } else {
      t("No address", "未获取地址")
    },
  )
  @browser.set_text(
    "wan-ip",
    if !up {
      "—"
    } else if sta {
      h.label("ip")
    } else {
      "198.51.100.10"
    },
  )
  @browser.set_text(
    "wan-flow",
    if setup {
      ""
    } else {
      flow(if lab { 2 } else { 0 })
    },
  )
  @browser.set_text(
    "lan-link",
    if sta {
      off
    } else if h.guest() {
      t("Virtual", "虚拟链路")
    } else {
      "AP"
    },
  )
  @browser.set_text("lan-ip", if sta { "—" } else { "192.0.2.1" })
  @browser.set_text(
    "lan-flow",
    if sta {
      ""
    } else {
      flow(if h.guest() { 1 } else { 0 })
    },
  )
  @browser.set_text(
    "client",
    if setup {
      off
    } else if up {
      t("Bound", "已获取地址")
    } else {
      t("Waiting", "等待租约")
    },
  )
  @browser.set_text(
    "pool",
    if sta {
      off
    } else {
      "192.0.2.100 – 192.0.2.103"
    },
  )
  @browser.set_text(
    "leases",
    if sta {
      "—"
    } else {
      h.number("leases").to_int().to_string() + " / 4"
    },
  )
  @browser.set_text("record", if sta { off } else { "plug.test → 192.0.2.1" })
  @browser.set_text(
    "answers",
    if sta {
      "—"
    } else {
      h.number("answers").to_int().to_string()
    },
  )
  @browser.set_text("updated", local_time())
  titles(
    if sta {
      t("Device traffic", "本机流量")
    } else if setup {
      t("LAN traffic", "LAN 流量")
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
  sample(h, if sta || !h.guest() { 0 } else if setup { 1 } else { 2 })
}

///|
extern "js" fn bind_relay(paint : (Int32, Int32, Int32) -> Unit) -> Unit =
  #|paint => {
  #| const el = id => document.getElementById(id)
  #| const dlg=el('unlock'), pin=el('pin'), submit=el('submit-pin')
  #| const t=(en,cn)=>document.documentElement.lang.startsWith('zh')?cn:en
  #| const note=el('power-note'), error=el('access')
  #| let token='',pending=null,app
  #| const locked=()=>el('cycle').hidden
  #| const send=(path,value)=>fetch(path,{method:'POST',headers:value?{'X-OpenLepus-Power':value}:{},redirect:'error',signal:AbortSignal.timeout(4000)})
  #| const forget=()=>{token='';pending=null;pin.value='';dlg.close()}
  #| addEventListener('pagehide',forget)
  #| el('cancel-pin').onclick=()=>dlg.close()
  #| dlg.onclose=()=>{pending=null;pin.value='';error.textContent=''}
  #| el('pin-form').onsubmit=async e=>{
  #|   e.preventDefault()
  #|   const intent=pending
  #|   if(!intent || submit.disabled)return
  #|   submit.disabled=true
  #|   error.textContent=''
  #|   try{
  #|     const request=send('/unlock',pin.value)
  #|     pin.value=''
  #|     const r=await request
  #|     const key=await r.text()
  #|     if(!dlg.open || pending!==intent)return
  #|     if(!r.ok || !/^[a-f0-9]{32}$/.test(key)){
  #|       error.textContent=r.status===429?t('Too many attempts. Wait 60 seconds.','尝试次数过多，请等待 60 秒。'):t('Incorrect PIN','PIN 不正确')
  #|       pin.focus()
  #|       return
  #|     }
  #|     token=key
  #|     dlg.close()
  #|     if(el('toggle').disabled || intent.state!==el('relay-state').textContent){
  #|       note.textContent=t('State changed. Check before switching.','状态已变化，请核对后重新操作。')
  #|       return
  #|     }
  #|     app.command(0)
  #|   }catch{error.textContent=t('Unable to verify','无法验证，请检查连接')}
  #|   finally{submit.disabled=false}
  #| }
  #| WebAssembly.instantiateStreaming(fetch('/ui.wasm'), {ui:{
  #|   paint,
  #|   async post(op) {
  #|     try {
  #|       const r=await send(['/off','/on','/cycle'][op],token)
  #|       if(r.status===403)token=''
  #|       if(!r.ok) throw Error()
  #|       note.textContent=''
  #|       app.observe((await r.json()).on,1)
  #|     } catch {note.textContent=t('Check output before retrying','操作未确认，请先核对输出');app.observe(-1,1)}
  #|   }
  #| }}).then(({instance})=>{
  #|   app=instance.exports
  #|   el('toggle').onclick=()=>{
  #|     if(!locked() || token)return app.command(0)
  #|     pending={state:el('relay-state').textContent}
  #|     el('pin-title').textContent=el('toggle').textContent+t(' · Power control',' · 电源控制')
  #|     dlg.showModal()
  #|   }
  #|   el('cycle').onclick=()=>app.command(1)
  #|   const feed=new EventSource('/events')
  #|   feed.onmessage=e=>app.observe(JSON.parse(e.data).on,0)
  #|   feed.onerror=()=>app.observe(-1,0)
  #| }).catch(()=>paint(0,0,1))
  #|}

///|
fn poll() -> Unit {
  fn next() {
    ignore(@browser.timer(1000, poll))
  }
  read_snapshot(
    h => {
      display(h)
      next()
    },
    () => {
      @browser.set_text(
        "updated",
        t("Last sample stale · retrying", "数据已过期，重试中"),
      )
      reset()
      next()
    },
  )
}

///|
fn main {
  layout()
  bind_plot()
  poll()
  bind_relay((s, c, b) => {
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
    @browser.set_text(
      "feedback",
      if c == 1 {
        ""
      } else {
        t("Reconnecting", "重新连接中")
      },
    )
    @browser.set_attr(
      "status",
      "data-state",
      if c == 1 {
        "fresh"
      } else {
        "stale"
      },
    )
    @browser.set_text(
      "toggle",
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
  })
}
