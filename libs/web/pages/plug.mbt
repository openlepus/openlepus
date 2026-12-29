///|
priv struct Plug {
  lang : @ui.Locale
  mode : PlugMode
}

///|
pub(all) enum PlugMode {
  Station
  Setup
  Lab
  Dual
}

///|
/// The plug uses the router view with a smaller catalogue. Keep unsupported
/// editors and their forms out of the firmware.
pub fn plug_assets(mode~ : PlugMode = Lab) -> (String, String) {
  let styles : StyleRegistry = { entries: [], }
  fn tree(lang : @ui.Locale) {
    let plug : Plug = { lang, mode, }
    let page : Dashboard = {
      lang,
      title: plug.label("Smart plug", "智能插座"),
      description: plug.label(
        "STA counts this device only. Check the relay type before switching.", "STA 仅统计本机收发。操作前请核对继电器类型。",
      ),
      rate_info: plug.label(
        "Rates use successive byte counters. Pause to inspect up to 60 seconds of samples.",
        "速率由相邻两次采样的字节差和时间差计算。暂停后可查看最近 60 秒内的样本。",
      ),
      router: true,
      tf: false,
      scope: "ESP32",
      cards: match mode {
        Station => [Throughput, Interface(Wan), Device, Memory]
        Setup => [Throughput, Interface(Lan), Device, Memory, Dns]
        Dual | Lab =>
          [Throughput, Interface(Wan), Interface(Lan), Device, Memory, Dns]
      },
      periods: [],
      selected: 0,
    }
    let network = [traffic_section(lang, show_volume=true)]
    for card in page.cards {
      if card is Interface(port) {
        network.push(plug.interface_panel(port))
      }
    }
    let controls = [
      system_info(
        lang,
        identity=fields([(plug.label("Processor", "处理器"), "processor")]),
        platform=fields([("Flash", "flash"), ("ESP-IDF", "idf")]),
        memory_title=plug.label("Heap used", "堆内存已用"),
        memory_details=fields([
          (plug.label("Minimum since ready", "就绪后最低可用"), "low"),
          (plug.label("Largest free block", "最大连续空闲块"), "largest"),
        ]),
      ),
      plug.management_panel(),
      power_panel(lang),
    ]
    let details = []
    if page.cards.contains(Dns) {
      details.push(plug.dns_panel())
    }
    if mode is Dual {
      details.push(plug.nat_panel())
    }
    page.view(console_layout(network, controls, details)).lower(styles)
  }
  let en = tree(En)
  let zh = tree(ZhCN)
  (
    en.to_html(zh, identify=@ui.Element::id),
    dashboard_stylesheet(styles) + plug_styles() + power_styles(),
  )
}

///|
fn plug_panel(
  title : String,
  symbol : String,
  value : String,
  rows : Array[(String, String)],
) -> View {
  network_panel(
    attrs=[Class("ui-settings-panel plug-summary")],
    summary=[
      icon(symbol),
      Text(title),
      el(Span, attrs=[Id(PlugField(value))], [Text("—")]),
    ],
    body=[el(Dl, fields(rows))],
  )
}

///|
fn Plug::label(self : Plug, en : String, cn : String) -> String {
  if self.lang is ZhCN {
    cn
  } else {
    en
  }
}

///|
fn Plug::management_panel(self : Plug) -> View {
  plug_panel(
    self.label("Management access", "管理访问"),
    "monitor",
    "management",
    [
      (self.label("Mode", "工作模式"), "profile"),
      (self.label("Interface", "接口"), "iface"),
      ..if self.mode is Dual {
        [(self.label("AP address", "AP 地址"), "ap-ip")]
      } else {
        []
      },
      ..if self.mode is (Setup | Lab) {
        [(self.label("Gateway", "网关"), "gateway")]
      } else {
        []
      },
      ..if self.mode is Station {
        [("mDNS", "mdns")]
      } else {
        []
      },
    ],
  )
}

///|
fn Plug::interface_panel(self : Plug, port : @ui.Port) -> View {
  let wireless = self.mode is (Dual | Setup)
  let title = match port {
    Wan => self.label("DHCP client", "DHCP 客户端")
    Lan => self.label("DHCP server", "DHCP 服务器")
  }
  let status = el(
    Span,
    attrs=[Id(if port == Wan { PlugField("client") } else { LeaseCount })],
    [Text("—")],
  )
  let overview : Array[View] = [Text(title), status]
  let panel = network_panel(
    attrs=[
      Class("port-details ui-settings-panel"),
      Id(
        PlugField(if port == Lan { "lease-details" } else { "client-details" }),
      ),
    ],
    summary=overview,
    body=match port {
      Wan => [self.dhcp_client()]
      Lan => self.dhcp_server()
    },
  )
  interface_card(
    self.lang,
    port,
    inline_probe=false,
    wlan=wireless && port == Lan,
    extra=[self.port_readings(port), panel],
  )
}

///|
fn Plug::port_readings(self : Plug, port : @ui.Port) -> View {
  let rows : Array[(String, String)] = match (port, self.mode) {
    (Wan, Station | Dual) =>
      [
        ("SSID", "ssid"),
        (self.label("Signal strength", "信号强度"), "signal"),
        (self.label("Default gateway", "默认网关"), "gateway"),
        (self.label("DNS server", "DNS 服务器"), "resolver"),
      ]
    (Lan, Dual) =>
      [("SSID", "hotspot"), (self.label("Address pool", "地址池"), "pool")]
    (Lan, _) => [(self.label("Address pool", "地址池"), "pool")]
    _ => []
  }
  div(
    "ui-settings-panel port-readings",
    if rows.is_empty() {
      []
    } else {
      [el(Dl, fields(rows))]
    },
  )
}

///|
fn Plug::dhcp_client(self : Plug) -> View {
  el(
    Dl,
    fields(
      [
        ..if self.mode is (Station | Dual) {
          [
            (self.label("Channel", "信道"), "channel"),
            (self.label("Security", "安全性"), "auth"),
          ]
        } else {
          []
        },
        (self.label("DHCP server", "DHCP 服务器"), "server"),
        (self.label("Lease time", "租期"), "lease-time"),
        (
          self.label("Lease remaining (est.)", "剩余租期（约）"),
          "lease-left",
        ),
      ],
    ),
  )
}

///|
fn Plug::dhcp_server(self : Plug) -> Array[View] {
  dhcp_leases(self.lang, expandable=false, before=[
    el(
      Dl,
      fields(
        [
          ..if self.mode is Dual {
            [(self.label("Security", "安全性"), "ap-auth")]
          } else {
            []
          },
          (self.label("Subnet mask", "子网掩码"), "pool-mask"),
          (self.label("Default gateway", "默认网关"), "pool-gateway"),
          (self.label("DNS server", "DNS 服务器"), "pool-dns"),
          (self.label("Lease time", "租期"), "pool-time"),
        ],
      ),
    ),
    el(H3, [Text(self.label("Active leases", "有效租约"))]),
  ])
}

///|
fn Plug::dns_panel(self : Plug) -> View {
  dns_panel(
    attrs=[Class("ui-settings-panel plug-summary")],
    summary=[
      icon("globe"),
      Text(self.label("DNS service", "DNS 服务")),
      el(Span, attrs=[Id(PlugField("record"))], [Text("—")]),
    ],
    metrics=[
      (
        self.label("DNS responses", "DNS 应答数"),
        PlugField("answers"),
        false,
      ),
      ("mDNS", PlugField("mdns"), false),
    ],
    placeholder="—",
  )
}

///|
fn Plug::nat_panel(self : Plug) -> View {
  plug_panel(
    self.label("NAT mappings", "NAT 连接表"),
    "activity",
    "nat-used",
    [
      ("TCP", "nat-tcp"),
      ("UDP", "nat-udp"),
      (self.label("Forced evictions", "强制淘汰"), "nat-evicted"),
    ],
  )
}

///|
fn plug_styles() -> String {
  (
    #|#status:is([data-state=stale],[data-state=partial]) #feedback::before{content:"●";margin-inline-end:6px}
    #|.network>.ui-port{grid-row:span 5}
    #|.port-readings{font-size:14px;min-width:0}
    #|.port-readings>dl{margin:8px 0}
    #|@media(max-width:620px),(min-width:801px) and (max-width:1100px){.port-readings>dl{grid-template-columns:minmax(0,1fr);gap:0}.port-readings>dl dd{text-align:start;margin-bottom:5px}.port-readings dt{color:var(--sub);font-size:12px}}
    #|.port-details{min-width:0;align-self:start}
    #|.port-details summary{display:flex;align-items:center;flex-wrap:wrap;gap:6px;min-height:44px;font-size:14px;font-weight:600}
    #|.port-details summary span{margin-inline-start:auto}
    #|.port-details summary .ui-icon:last-child{margin:0}
    #|.port-details dl,.port-details h3,.plug-summary dl{font-size:14px}
    #|.plug-summary summary{min-height:44px;flex-wrap:wrap}
    #|.plug-summary summary span{margin-inline-start:auto;font-size:14px;font-weight:500;color:var(--sub);overflow-wrap:anywhere}
    #|.plug-summary summary .ui-icon:last-child{margin:0}
    #|.console .plug-summary{padding:6px 0}
    #|@media(max-width:620px),(min-width:801px) and (max-width:1100px){.console .network:has(.port-details[open]){grid-template-columns:minmax(0,1fr)}.console .network:has(.port-details[open])>.ui-port{grid-column:1/-1;grid-row:auto;grid-template-rows:auto;border-inline-start:0;padding:16px 0}}
    #|.network>.ui-settings-panel{padding:16px 0;border-top:1px solid var(--border)}
    #|.transfer-volume{display:block;font-size:13px;color:var(--sub);font-variant-numeric:tabular-nums;margin-top:3px;line-height:1.5}
    #|.rates{margin-bottom:30px}.rates .reading strong{font-variant-numeric:tabular-nums}
    #|#traffic-scale{top:-19px;left:0;padding:0;color:var(--sub)}
    #|#traffic-when{color:var(--accent);font-weight:600}
    #|#ssid{unicode-bidi:plaintext;white-space:pre-wrap}
    #|.network>.ui-port:only-of-type,.network>.ui-port:last-child:nth-child(2){grid-column:1/-1}
  )
}

///|
fn fields(rows : Array[(String, String)]) -> Array[View] {
  let values = []
  for item in rows {
    let (label, id) = item
    values.push(el(Dt, [Text(label)]))
    values.push(el(Dd, attrs=[Id(PlugField(id))], [Text("—")]))
  }
  values
}
