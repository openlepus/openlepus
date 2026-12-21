///|
fn mount(
  page : String,
  update : FuncRef[(Int32) -> Unit],
  select : FuncRef[(Int32) -> Unit],
  submit : FuncRef[() -> Unit],
  finish : FuncRef[(Int32) -> Unit],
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
  mut trial : Bool
  mut revision : Int32
}

///|
let editor : Editor = { port: 0, revision: 0, trial: false, }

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
  if editor.port == 0 ||
    (pending && (!editor.trial || editor.revision != revision())) ||
    (editor.trial && !pending) {
    select_port(
      if pending {
        read(152)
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
      "P" +
      read(152).to_string() +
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
    "</h1><span>Zephyr · 10.0.2.15</span></div>" +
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
    "</th></tr></thead><tbody id=fdb></tbody></table></article></section>" +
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
  )
}
