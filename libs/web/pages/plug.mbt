///|
fn plug_panel(
  title : String,
  symbol : String,
  rows : Array[(String, String)],
) -> View {
  el(Section, attrs=[Class("ui-settings-panel")], [
    el(H2, [icon(symbol), Text(title)]),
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
fn Dashboard::link_panel(self : Dashboard) -> View {
  plug_panel(
    if self.mode is Some(Station | Dual) {
      self.label("Wi-Fi connection", "无线连接")
    } else {
      self.label("Network", "网络")
    },
    "wifi",
    [
      (self.label("Interface", "接口"), "iface"),
      (self.label("Profile", "工作模式"), "profile"),
      ..if self.mode is Some(Station | Dual) {
        [
          ("SSID", "ssid"),
          (self.label("Signal", "信号强度"), "signal"),
          (self.label("Channel", "信道"), "channel"),
          (self.label("AP security", "热点认证方式"), "auth"),
        ]
      } else {
        []
      },
      ..if self.mode is Some(Dual) {
        [(self.label("Setup SSID", "热点名称"), "hotspot")]
      } else {
        []
      },
      ..if self.mode is Some(Setup) {
        [
          (self.label("AP address", "AP 地址"), "ap-ip"),
          (self.label("Traffic", "流量"), "ap-flow"),
        ]
      } else {
        []
      },
    ],
  )
}

///|
fn Dashboard::diagnostic_panel(self : Dashboard) -> View {
  plug_panel(
    self.label("Network diagnostics", "网络诊断"),
    "shield-check",
    [
      (self.label("Management IP", "管理地址"), "management"),
      (self.label("Gateway", "网关"), "gateway"),
    ],
  )
}

///|
fn Dashboard::dns_panel(self : Dashboard) -> View {
  plug_panel(
    self.label("DNS service", "DNS 服务"),
    "globe",
    [
      ..if self.mode is Some(Setup | Lab | Dual) {
        [
          (self.label("Local record", "本地记录"), "record"),
          (self.label("Replies generated", "已生成应答"), "answers"),
        ]
      } else {
        []
      },
      ("mDNS", "mdns"),
    ],
  )
}

///|
fn Dashboard::nat_panel(self : Dashboard) -> View {
  plug_panel(self.label("NAT mappings", "NAT 连接表"), "activity", [
    (self.label("In use", "已用表项"), "nat-used"),
    ("TCP", "nat-tcp"),
    ("UDP", "nat-udp"),
    (self.label("Forced evictions", "强制淘汰"), "nat-evicted"),
  ])
}

///|
fn Dashboard::dhcp_panel(self : Dashboard) -> View {
  plug_panel(
    if self.mode is Some(Station | Dual) {
      if self.mode is Some(Dual) {
        self.label("DHCP client and leases", "DHCP 客户端与租约")
      } else {
        self.label("DHCP client", "DHCP 客户端")
      }
    } else {
      self.label("DHCP leases", "DHCP 租约")
    },
    "monitor",
    [
      ..if self.mode is Some(Station | Dual) {
        [
          (self.label("IPv4 address", "IPv4 地址"), "management"),
          (self.label("Gateway", "网关"), "gateway"),
          ("DNS", "resolver"),
          (self.label("DHCP server", "DHCP 服务器"), "server"),
          (self.label("Lease duration", "租期"), "lease-time"),
          (
            self.label("Time left (est.)", "剩余租期（约）"),
            "lease-left",
          ),
        ]
      } else {
        []
      },
      ..if self.mode is Some(Station | Lab | Dual) {
        [(self.label("Status", "状态"), "client")]
      } else {
        []
      },
      ..if self.mode is Some(Setup | Lab | Dual) {
        [
          (self.label("Address pool", "地址池"), "pool"),
          (self.label("Active leases", "有效租约"), "leases"),
        ]
      } else {
        []
      },
    ],
  )
}

///|
fn plug_styles() -> String {
  (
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
