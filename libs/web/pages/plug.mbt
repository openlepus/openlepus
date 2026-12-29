///|
fn plug_panel(
  title : String,
  symbol : String,
  value : String,
  rows : Array[(String, String)],
) -> View {
  el(Details, attrs=[Class("ui-settings-panel plug-summary")], [
    el(Summary, [
      icon(symbol),
      Text(title),
      el(Span, attrs=[Id(PlugField(value))], [Text("—")]),
      icon("chevron-down"),
    ]),
    el(Dl, fields(rows)),
  ])
}

///|
fn Dashboard::label(self : Dashboard, en : String, cn : String) -> String {
  if self.lang is ZhCN {
    cn
  } else {
    en
  }
}

///|
fn Dashboard::power_panel(self : Dashboard) -> View {
  el(
    Section,
    attrs=[Class("ui-settings-panel"), Id(PlugField("power-panel"))],
    [el(H2, [icon("activity"), Text(self.label("Power", "电源控制"))])],
  )
}

///|
fn Dashboard::management_panel(self : Dashboard) -> View {
  plug_panel(
    self.label("Management access", "管理访问"),
    "monitor",
    "management",
    [
      (self.label("Mode", "工作模式"), "profile"),
      (self.label("Interface", "接口"), "iface"),
      ..if self.mode is Some(Dual) {
        [(self.label("AP address", "AP 地址"), "ap-ip")]
      } else {
        []
      },
      ..if self.mode is Some(Setup | Lab) {
        [(self.label("Gateway", "网关"), "gateway")]
      } else {
        []
      },
      ..if self.mode is Some(Station) {
        [("mDNS", "mdns")]
      } else {
        []
      },
    ],
  )
}

///|
fn Dashboard::plug_interface(self : Dashboard, port : @ui.Port) -> View {
  let wireless = self.mode is Some(Dual | Setup)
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
  let panel = el(
    Details,
    attrs=[
      Class("port-details ui-settings-panel"),
      Id(
        PlugField(if port == Lan { "lease-details" } else { "client-details" }),
      ),
    ],
    [
      el(Summary, [..overview, icon("chevron-down")]),
      ..match port {
        Wan => [self.dhcp_client()]
        Lan => self.dhcp_server()
      },
    ],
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
fn Dashboard::port_readings(self : Dashboard, port : @ui.Port) -> View {
  let rows : Array[(String, String)] = match (port, self.mode) {
    (Wan, Some(Station | Dual)) =>
      [
        ("SSID", "ssid"),
        (self.label("Signal strength", "信号强度"), "signal"),
        (self.label("Default gateway", "默认网关"), "gateway"),
        (self.label("DNS server", "DNS 服务器"), "resolver"),
      ]
    (Lan, Some(Dual)) =>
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
fn Dashboard::dhcp_client(self : Dashboard) -> View {
  el(
    Dl,
    fields(
      [
        ..if self.mode is Some(Station | Dual) {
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
fn Dashboard::dhcp_server(self : Dashboard) -> Array[View] {
  [
    el(
      Dl,
      fields(
        [
          ..if self.mode is Some(Dual) {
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
    ..lease_rows(self.lang, expandable=false),
  ]
}

///|
fn Dashboard::dns_panel(self : Dashboard) -> View {
  plug_panel(self.label("DNS service", "DNS 服务"), "globe", "record", [
    (self.label("DNS responses", "DNS 应答数"), "answers"),
    ("mDNS", "mdns"),
  ])
}

///|

///|
fn Dashboard::nat_panel(self : Dashboard) -> View {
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
    #|.console :is(h2,summary)[aria-description]{position:relative}
    #|.console :is(h2,summary)[aria-description]::after{content:"!";display:grid;place-items:center;width:15px;height:15px;flex:none;border-radius:50%;background:var(--warn);color:var(--page);font:bold 11px/1 system-ui}
    #|.console :is(h2,summary)[aria-description]:is(:focus,:hover)::before{content:attr(aria-description);position:absolute;inset-inline-start:0;bottom:100%;z-index:2;padding:5px 9px;border-radius:6px;background:var(--text);color:var(--page);font:500 13px/1.4 system-ui;pointer-events:none}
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
    #|.controls:has(.relay)>.ui-settings-panel{padding:16px 0}
    #|.controls:has(.relay)>.ui-settings-panel>dl{margin:12px 0 0}
    #|.controls .relay{margin-top:12px;display:flex;align-items:center;justify-content:space-between;gap:8px;flex-wrap:wrap}
    #|.relay button{color:var(--accent);padding:0 12px}
    #|.relay button[hidden]{display:none}
    #|.relay small,#power-note{display:block;color:var(--muted);font-size:13px}
    #|#relay-state[data-on="yes"]{color:var(--positive)}
    #|#toggle{position:relative;padding:0;background:transparent}
    #|#toggle::before,#toggle::after{content:"";border-radius:20px}
    #|#toggle::before{width:36px;height:20px;background:var(--muted)}
    #|#toggle::after{position:absolute;width:14px;height:14px;background:var(--page);transform:translateX(-8px)}
    #|#toggle[aria-checked="true"]::before{background:var(--accent)}
    #|#toggle[aria-checked="true"]::after{transform:translateX(8px)}
    #|#toggle:enabled:hover::before{outline:3px solid var(--soft)}
    #|@media (prefers-reduced-motion:no-preference){#toggle::after{transition:transform 150ms ease}}
    #|#cancel-pin{color:var(--text);background:var(--soft);min-height:36px;min-width:72px;border-radius:8px}
    #|#unlock{width:min(320px,94vw);padding:20px}
    #|#unlock::backdrop{background:rgba(0,0,0,0.45)}
    #|#pin-form p{color:var(--muted);margin:8px 0 16px}
    #|#pin{display:grid;grid-template-columns:repeat(6,minmax(0,36px));justify-content:space-between;gap:6px}
    #|#pin input{width:100%;min-width:0;height:40px;padding:0;border:1px solid var(--border);background:var(--page);color:var(--text);border-radius:7px;text-align:center;font-size:18px}
    #|#pin input:focus{outline:2px solid var(--accent);outline-offset:0}
    #|#access{font-size:13px;color:var(--warn);margin:8px 0}
    #|.pin-actions{display:flex;align-items:center;justify-content:flex-end;gap:20px;margin-top:16px}
    #|#meter dl{display:grid;grid-template-columns:minmax(0,1fr) auto;gap:8px 12px;margin:12px 0}
    #|#meter dd{text-align:right;font-weight:600}
    #|#meter svg{display:block;width:100%;height:90px;overflow:visible;color:var(--accent);border-bottom:1px solid var(--border);margin:10px 0 4px}
    #|#meter .meter-axis{display:flex;align-items:center;justify-content:space-between;font-size:12px;color:var(--muted)}
    #|#meter select{font:inherit;border:0;background:var(--page);color:var(--text);padding:5px 0}
  )
}
