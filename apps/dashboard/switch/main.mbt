///|
fn mount(
  page : String,
  update : FuncRef[(Int32) -> Unit],
  select : FuncRef[(Int32) -> Unit],
  submit : FuncRef[() -> Unit],
  finish : FuncRef[(Int32) -> Unit],
  network : FuncRef[(Int32) -> Unit],
) -> Unit = "ui" "mount"

///|
fn language() -> Bool = "ui" "chinese"

///|
fn html(id : String, markup : String) -> Unit = "ui" "html"

///|
fn read(offset : Int32) -> Int32 = "ui" "word"

///|
fn number(offset : Int32) -> String = "ui" "counter"

///|
fn mac(offset : Int32) -> String = "ui" "mac"

///|
fn input(id : String) -> String = "ui" "input"

///|
fn mark(index : Int32) -> Unit = "ui" "mark"

///|
fn send(
  revision : Int32,
  port : Int32,
  flags : Int32,
  pvid : Int32,
  tags : String,
) -> Unit = "ui" "send"

///|
priv struct Editor {
  mut port : Int32
  mut slot : Int32
  mut trial : Bool
  mut network_revision : Int32
  mut loaded : Bool
  mut revision : Int32
}

///|
let editor : Editor = {
  port: 0,
  slot: 0,
  revision: 0,
  trial: false,
  network_revision: 0,
  loaded: false,
}

///|
fn t(en : String, zh : String) -> String {
  if language() {
    zh
  } else {
    en
  }
}

///|
fn row(p : Int32) -> Int32 {
  4 + (p - 1) * 64
}

///|
fn tagged(p : Int32) -> Array[Int32] {
  let ids = []
  for i in 0..<8 {
    let v = read(row(p) + 4 + i * 2)
    if v > 0 {
      ids.push(v)
    }
  }
  ids
}

///|
fn list(ids : Array[Int32]) -> String {
  ids.map(i => i.to_string()).join(", ")
}

///|
fn revision() -> Int32 {
  (read(0) << 16) | read(2)
}

///|
fn select_port(p : Int32) -> Unit {
  if p < 1 || p > 5 {
    return
  }
  editor.port = p
  editor.revision = revision()
  let flags = read(row(p))
  let trunk = if (flags & 1) != 0 { "selected" } else { "" }
  let enabled = if (flags & 2) != 0 { "checked" } else { "" }
  let isolated = if (flags & 4) != 0 { "checked" } else { "" }
  let native = read(row(p) + 2)
  let tags = list(tagged(p))
  html(
    "editor",
    "<h2>" +
    t("Port ", "端口 ") +
    p.to_string() +
    "</h2>" +
    "<label>" +
    t("Mode", "端口模式") +
    "<select id=mode><option value=a>Access</option><option value=t " +
    trunk +
    ">Trunk</option></select></label>" +
    "<label>PVID<input id=pvid inputmode=numeric maxlength=4 value='" +
    native.to_string() +
    "'></label>" +
    "<label id=tagfield>" +
    t("Tagged VLANs", "带标签 VLAN") +
    "<input id=tags maxlength=64 placeholder='10, 20' value='" +
    tags +
    "'></label>" +
    "<p id=hint>" +
    t(
      "Use PVID 0 for tagged only. List up to 8 VLANs separated by commas.", "仅接收带标签帧时，PVID 设为 0。最多填写 8 个 VLAN，用英文逗号分隔。",
    ) +
    "</p>" +
    "<label class=check><input type=checkbox id=enabled " +
    enabled +
    ">" +
    t("Enable port", "启用端口") +
    "</label>" +
    "<label class=check><input type=checkbox id=isolated " +
    isolated +
    ">" +
    t("Isolate from other isolated ports", "与其他隔离端口互相隔离") +
    "</label>" +
    "<button id=save type=submit>" +
    t("Try changes", "试用更改") +
    "</button><button id=reset type=button>" +
    t("Reload", "重新载入") +
    "</button>" +
    "<p id=note role=status></p>",
  )
  mark(p)
}

///|
fn vid(text : String) -> Int32 {
  guard text.length() >= 1 &&
    text.length() <= 4 &&
    text.iter().all(c => c.is_ascii_digit()) else {
    return -1
  }
  let n = @string.parse_int(text, radix=10) catch { _ => return -1 }
  if n <= 4094 {
    n
  } else {
    -1
  }
}

///|
fn submit() -> Unit {
  let trunk = input("mode") == "t"
  let native = vid(input("pvid"))
  let ids = []
  let error = t(
    "Check VLANs (1–4094). Use distinct IDs and keep the PVID out of the tagged list.",
    "请检查 VLAN（1–4094），确保编号不重复且带标签列表不包含 PVID。",
  )
  if trunk && input("tags").trim().length() > 0 {
    for part in input("tags").split(",") {
      let id = vid(part.trim().to_owned())
      if id < 1 || id == native || ids.contains(id) || ids.length() >= 8 {
        html("note", error)
        return
      }
      ids.push(id)
    }
  }
  if native < 0 || (native == 0 && ids.length() == 0) {
    html("note", error)
    return
  }
  let flags = (if trunk { 1 } else { 0 }) +
    (if input("enabled") == "1" { 2 } else { 0 }) +
    (if input("isolated") == "1" { 4 } else { 0 })
  html("note", t("Starting trial…", "正在启动试用…"))
  send(editor.revision, editor.port, flags, native, list(ids))
}

///|
fn matrix() -> Unit {
  let ids : Array[Int32] = []
  for p in 1..<6 {
    let values = tagged(p)
    values.push(read(row(p) + 2))
    for id in values {
      if id != 0 && !ids.contains(id) {
        ids.push(id)
      }
    }
  }
  ids.sort()
  let mut rows = ""
  for id in ids {
    rows += "<tr><th>" + id.to_string() + "</th>"
    for p in 1..<6 {
      rows += if read(row(p) + 2) == id {
        "<td><b>U</b></td>"
      } else if tagged(p).contains(id) {
        "<td><strong>T</strong></td>"
      } else {
        "<td>·</td>"
      }
    }
    rows += "</tr>"
  }
  html("matrix", rows)
}

///|
fn update(status : Int32) -> Unit {
  if status != 200 && status != 201 {
    html(
      "netnote",
      if status == 409 {
        t(
          "Conflict. Reload settings before retrying.", "配置冲突，请重新载入后再试。",
        )
      } else {
        t("Network update unavailable", "网络设置暂不可用")
      },
    )
    html(
      "health",
      if status == 409 {
        t("Settings changed", "配置已变化")
      } else {
        t("Update failed", "更新失败")
      },
    )
    if editor.port != 0 {
      html(
        "note",
        if status == 409 {
          t(
            "Reload this port before editing again.", "请重新载入端口配置再编辑。",
          )
        } else {
          t(
            "Check the connection and reload before retrying.", "请检查连接并重新载入后再试。",
          )
        },
      )
    }
    return
  }
  html("health", "<i></i>" + t("Live", "实时"))
  let mut rows = ""
  for p in 1..<6 {
    let base = row(p)
    let flags = read(base)
    let id = p.to_string()
    let mode = if (flags & 1) != 0 { "Trunk" } else { "Access" }
    let on = (flags & 2) != 0
    let label = if on { mode } else { t("Disabled", "已禁用") }
    html(
      "socket" + id,
      "<span class='jack " +
      (if on { "up" } else { "" }) +
      "'><i></i></span><b>P" +
      id +
      "</b><small>" +
      label +
      "</small>",
    )
    let mut values = ""
    for n in 0..<5 {
      values += "<td>" + number(base + 24 + n * 8) + "</td>"
    }
    rows += "<tr><th>P" + id + "</th>" + values + "</tr>"
  }
  html("traffic", rows)
  matrix()
  let mut entries = ""
  for i in 0..<64 {
    let offset = 324 + i * 10
    let p = read(offset)
    if p != 0 {
      entries += "<tr><td>" +
        mac(offset + 4) +
        "</td><td>" +
        read(offset + 2).to_string() +
        "</td><td>P" +
        p.to_string() +
        "</td></tr>"
    }
  }
  html(
    "fdb",
    if entries == "" {
      "<tr><td colspan=3>" +
      t("No addresses learned yet", "暂无已学习的地址") +
      "</td></tr>"
    } else {
      entries
    },
  )
  let seconds = read(24)
  let pending = seconds > 0
  let outcome = read(26)
  if pending && read(152) >= 6 {
    editor.slot = read(152) - 6
  }
  if !editor.loaded ||
    editor.trial != pending ||
    (pending && editor.network_revision != revision()) {
    load_network()
  }
  live_network()
  if editor.port == 0 ||
    (pending && (!editor.trial || editor.revision != revision())) ||
    (editor.trial && !pending) {
    select_port(
      if pending {
        if read(152) >= 6 {
          1
        } else {
          read(152)
        }
      } else if editor.port == 0 {
        1
      } else {
        editor.port
      },
    )
  }
  editor.trial = pending
  if pending {
    html(
      "remaining",
      (if read(152) >= 6 {
        t("Network", "网络")
      } else {
        "P" + read(152).to_string()
      }) +
      t(" · Reverting in ", " · 自动回滚倒计时 ") +
      seconds.to_string() +
      t(" s", " 秒"),
    )
    html(
      "warning",
      if outcome == 3 {
        t(
          "Save failed. Retry or revert.", "保存失败，请重试或回滚。",
        )
      } else {
        t(
          "Check connectivity before confirming.", "请在确认前检查网络连通性。",
        )
      },
    )
  }
  html(
    "storage",
    if pending {
      ""
    } else if outcome == 2 {
      t("Previous settings restored", "已恢复原配置")
    } else if read(88) != 0 {
      t("Confirmed settings on flash", "已使用 Flash 中的确认配置")
    } else {
      t("Factory settings", "出厂配置")
    },
  )
  if status == 201 && outcome == 1 {
    html("note", t("Saved to flash", "已保存到 Flash"))
  }
}

///|
fn main {
  let mut ports = ""
  let mut heads = ""
  for i in 1..<6 {
    let p = i.to_string()
    ports += "<button type=button disabled data-port='" +
      p +
      "' id=socket" +
      p +
      ">P" +
      p +
      "</button>"
    heads += "<th>P" + p + "</th>"
  }
  let title = t("Switch", "交换机")
  let port = t("Port", "端口")
  mount(
    "<header><div><img src='/symbol.svg' alt=''>OpenLepus</div><nav><span id=health role=status>" +
    t("Connecting…", "连接中…") +
    "</span><a href='?lang=" +
    t("zh", "en") +
    "'>" +
    t("简体中文", "English") +
    "</a></nav></header>" +
    "<main><div class=title><h1>" +
    title +
    "</h1><span id=active></span></div>" +
    "<div class=grid><section><div class=panel><div class=face><b>SW–05</b><span>QEMU &nbsp; / &nbsp; ARM64</span></div><div class=ports>" +
    ports +
    "</div></div>" +
    "<article><h2>" +
    t("Port counters", "端口统计") +
    "</h2><div class=scroll><table><thead><tr><th>" +
    port +
    "</th><th>" +
    t("RX frames", "接收帧") +
    "</th><th>" +
    t("TX frames", "发送帧") +
    "</th><th>" +
    t("RX bytes", "接收字节") +
    "</th><th>" +
    t("TX bytes", "发送字节") +
    "</th><th>" +
    t("Drops", "丢弃") +
    "</th></tr></thead><tbody id=traffic></tbody></table></div><p>" +
    t(
      "TX counts requested copies. Drops include filtered frames.", "发送统计按请求转发的副本计算，丢弃包含被过滤的帧。",
    ) +
    "</p></article>" +
    "<article><h2>" +
    t("VLAN membership", "VLAN 成员") +
    "</h2><table class=vlans><thead><tr><th>VLAN</th>" +
    heads +
    "</tr></thead><tbody id=matrix></tbody></table><p>" +
    t(
      "U · Untagged (PVID)　 T · Tagged", "U · 无标签（PVID）　 T · 带标签",
    ) +
    "</p></article>" +
    "<article><h2>" +
    t("Learned addresses", "MAC 地址表") +
    "</h2><table><thead><tr><th>MAC</th><th>VLAN</th><th>" +
    port +
    "</th></tr></thead><tbody id=fdb></tbody></table></article><article id=network><h2>" +
    t("Management and services", "管理与服务") +
    "</h2><label>" +
    t("VLAN profile", "VLAN 配置") +
    "<select id=scope></select></label><p id=address></p><form id=netform></form><p id=netnote role=status></p></article><article><h2>" +
    t("DHCP leases", "DHCP 租约") +
    "</h2><div class=scroll><table><thead><tr><th>IPv4</th><th>MAC</th><th>" +
    t("Remaining", "剩余时间") +
    "</th></tr></thead><tbody id=leases></tbody></table></div></article></section>" +
    "<aside><div id=trial><strong id=remaining></strong><p id=warning></p><button id=confirm>" +
    t("Confirm and save", "确认并保存") +
    "</button><button id=cancel>" +
    t("Revert", "立即回滚") +
    "</button></div><p id=storage role=status></p><form id=editor></form><p>" +
    t(
      "Only confirmed settings survive a restart. Lights show administrative state.",
      "重启后只保留已确认的配置。端口灯表示管理启用状态。",
    ) +
    "</p></aside></div></main>",
    status => update(status),
    p => select_port(p),
    () => submit(),
    action => if editor.trial { send(revision(), 0, action, 0, "") },
    action => {
      if action == 1 {
        submit_network()
      } else {
        if action >= 2 && action <= 5 {
          editor.slot = action - 2
        }
        load_network()
        live_network()
      }
    },
  )
}

///|
fn octet(at : Int32) -> Int32 {
  read(at) >> 8
}

///|
fn base() -> Int32 {
  964 + editor.slot * 1224
}

///|
fn prefix() -> String {
  let at = base() + 20
  octet(at).to_string() +
  "." +
  octet(at + 1).to_string() +
  "." +
  octet(at + 2).to_string() +
  "."
}

///|
fn ipv4(n : Int32) -> String {
  prefix() + n.to_string()
}

///|
fn current_name() -> String {
  let mut s = ""
  for i in 0..<octet(base() + 4) {
    s += octet(base() + 9 + i).to_byte().to_char().to_string()
  }
  s
}

///|
fn live_network() -> Unit {
  let active = octet(base() + 19)
  let addr = if (octet(base()) & 16) != 0 {
    t("Off", "未启用")
  } else if active == 0 {
    t("Waiting for DHCP", "等待 DHCP 分配")
  } else {
    ipv4(active)
  }
  html("active", "VLAN " + read(base() + 7).to_string() + " · " + addr)
  html(
    "address",
    addr +
    (if (octet(base()) & 18) == 2 {
      " · " + current_name() + ".test"
    } else {
      ""
    }),
  )
  let mut rows = ""
  for i in 0..<100 {
    let at = base() + 24 + 12 * i
    if read(at) != 0 {
      rows += "<tr><td>" +
        ipv4(octet(at + 3)) +
        "</td><td>" +
        mac(at + 4) +
        "</td><td>" +
        read(at + 10).to_string() +
        t(" s", " 秒") +
        "</td></tr>"
    }
  }
  html(
    "leases",
    if rows == "" {
      "<tr><td colspan=3>" +
      t("No active leases", "暂无有效租约") +
      "</td></tr>"
    } else {
      rows
    },
  )
}

///|
fn load_network() -> Unit {
  editor.loaded = true
  editor.network_revision = revision()
  let flags = octet(base())
  let mut choices = ""
  for i in 0..<4 {
    let at = 964 + 1224 * i
    choices += "<option value=" +
      i.to_string() +
      (if i == editor.slot { " selected" } else { "" }) +
      ">VLAN " +
      read(at + 7).to_string() +
      (if (octet(at) & 16) != 0 { t(" · Off", " · 未启用") } else { "" }) +
      "</option>"
  }
  html("scope", choices)
  fn field(id : String, label : String, value : String) -> String {
    "<label>" +
    label +
    "<input required id=" +
    id +
    " value='" +
    value +
    "'></label>"
  }
  fn check(id : String, label : String, bit : Int32) -> String {
    "<label class=check><input type=checkbox id=" +
    id +
    (if ((flags ^ 24) & bit) != 0 { " checked" } else { "" }) +
    ">" +
    label +
    "</label>"
  }
  html(
    "netform",
    check("enabledScope", t("Enable VLAN services", "启用 VLAN 服务"), 16) +
    check("manage", t("Allow Web management", "允许 Web 管理"), 8) +
    "<div class=fields>" +
    field(
      "lanip",
      t("Static IPv4 /24", "静态 IPv4 /24"),
      ipv4(octet(base() + 1)),
    ) +
    field("lanvid", t("VLAN ID", "VLAN ID"), read(base() + 7).to_string()) +
    "</div>" +
    check(
      "autoip",
      t("Obtain IPv4 via DHCP on P1", "通过 P1 自动获取 IPv4"),
      4,
    ) +
    check("dhcp", t("DHCP server", "DHCP 服务"), 1) +
    "<div class=fields>" +
    field("first", t("Pool start", "起始地址"), ipv4(octet(base() + 2))) +
    field("last", t("Pool end", "结束地址"), ipv4(octet(base() + 3))) +
    field(
      "ttl",
      t("Lease (seconds)", "租期（秒）"),
      read(base() + 5).to_string(),
    ) +
    field(
      "hostname",
      t("Host under .test", "主机名（.test）"),
      current_name(),
    ) +
    "</div>" +
    check("dns", t("Local DNS", "本地 DNS"), 2) +
    "<p>" +
    t(
      "Use a distinct private /24 or 192.0.2.0/24, up to 100 leases and a lowercase label of 1–10 characters. Set port membership separately.",
      "使用独立的私有 /24 网段或 192.0.2.0/24，地址池最多 100 个地址，主机名用 1–10 个小写字母、数字或连字符。请另行设置端口成员。",
    ) +
    "</p><button id=netapply>" +
    t("Try network settings", "试用网络配置") +
    "</button><button id=netreset type=button>" +
    t("Reload", "重新载入") +
    "</button>",
  )
  html("netnote", "")
}

///|
fn submit_network() -> Unit {
  let parts = input("lanip").split(".").map(p => vid(p.to_owned())).to_array()
  guard parts.length() == 4 && parts.iter().all(x => x >= 0 && x < 256) else {
    html("netnote", t("Enter an IPv4 address.", "请输入 IPv4 地址。"))
    return
  }
  let subnet = parts[0].to_string() +
    "." +
    parts[1].to_string() +
    "." +
    parts[2].to_string() +
    "."
  fn host(id : String) -> Int32 {
    let text = input(id)
    guard text.has_prefix(subnet) else { return -1 }
    let n = vid(text[subnet.length():].to_owned())
    if n > 0 && n < 255 && subnet + n.to_string() == text {
      n
    } else {
      -1
    }
  }
  let addr = host("lanip")
  let first = host("first")
  let last = host("last")
  let lifetime = @string.parse_int(input("ttl"), radix=10) catch { _ => 0 }
  let vlan = vid(input("lanvid"))
  let name = input("hostname")
  let flags = (if input("dhcp") == "1" { 1 } else { 0 }) +
    (if input("dns") == "1" { 2 } else { 0 }) +
    (if input("autoip") == "1" { 4 } else { 0 }) +
    (if input("manage") == "1" { 0 } else { 8 }) +
    (if input("enabledScope") == "1" { 0 } else { 16 })
  if (flags & 16) == 0 {
    for i in 0..<4 {
      let at = 964 + 1224 * i
      if i != editor.slot &&
        (octet(at) & 16) == 0 &&
        (
          read(at + 7) == vlan ||
          (
            read(at + 20) == parts[0] * 256 + parts[1] &&
            octet(at + 22) == parts[2]
          )
        ) {
        html(
          "netnote",
          t(
            "VLAN ID and subnet must be unique.", "VLAN ID 和网段不能重复。",
          ),
        )
        return
      }
    }
  }
  guard (
      parts[0] == 10 ||
      (parts[0] == 172 && parts[1] >= 16 && parts[1] <= 31) ||
      (parts[0] == 192 && parts[1] == 168) ||
      subnet == "192.0.2."
    ) &&
    subnet != "10.0.2." &&
    ((flags & 4) == 0 || ((flags & 16) == 0 && subnet == "192.0.2.")) &&
    addr > 0 &&
    first > 0 &&
    last >= first &&
    last - first < 100 &&
    (addr < first || addr > last) &&
    lifetime >= 8 &&
    lifetime <= 65535 &&
    vlan > 0 &&
    name.length() >= 1 &&
    name.length() <= 10 &&
    name
    .iter()
    .all(c => (c >= 'a' && c <= 'z') || c.is_ascii_digit() || c == '-') &&
    !name.has_prefix("-") &&
    !name.has_suffix("-") &&
    (flags & 5) != 5 else {
    html(
      "netnote",
      t(
        "Check IPv4, pool, VLAN, name and lease (8–65535 seconds).", "请检查 IP、地址池、VLAN、主机名和租期（8–65535 秒）。",
      ),
    )
    return
  }
  let words = [last * 256 + name.length(), lifetime, vlan]
  for i in 0..<5 {
    let j = i * 2
    words.push(
      (if j < name.length() { name[j].to_int() * 256 } else { 0 }) +
      (if j + 1 < name.length() { name[j + 1].to_int() } else { 0 }),
    )
  }
  words.push(parts[0] * 256 + parts[1])
  words.push(parts[2] * 256)
  send(
    editor.network_revision,
    6 + editor.slot,
    flags,
    addr * 256 + first,
    list(words),
  )
}
