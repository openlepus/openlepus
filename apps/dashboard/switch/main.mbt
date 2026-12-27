///|
fn mount(
  update : FuncRef[(Int32) -> Unit],
  select : FuncRef[(Int32) -> Unit],
  submit : FuncRef[() -> Unit],
  finish : FuncRef[(Int32) -> Unit],
  network : FuncRef[(Int32) -> Unit],
) -> Unit = "ui" "mount"

///|
fn language() -> Bool = "ui" "chinese"

///|
fn sync_mode() -> Unit = "ui" "syncMode"

///|
fn text(id : String, value : String) -> Unit = "ui" "text"

///|
fn value(id : String, data : String) -> Unit = "ui" "value"

///|
fn render_table(id : String, data : String, empty : String) -> Unit = "ui" "table"

///|
fn socket(id : String, on : Bool, label : String) -> Unit = "ui" "socket"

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
  text("port-number", p.to_string())
  value("mode", if (flags & 1) != 0 { "t" } else { "a" })
  value("enabled", (flags & 2).to_string())
  value("isolated", (flags & 4).to_string())
  value("pvid", read(row(p) + 2).to_string())
  value("tags", list(tagged(p)))
  text("note", "")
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
        text("note", error)
        return
      }
      ids.push(id)
    }
  }
  if native < 0 || (native == 0 && ids.length() == 0) {
    text("note", error)
    return
  }
  let flags = (if trunk { 1 } else { 0 }) +
    (if input("enabled") == "1" { 2 } else { 0 }) +
    (if input("isolated") == "1" { 4 } else { 0 })
  text("note", t("Starting trial…", "正在启动试用…"))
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
  let rows = ids.map(id => {
    let cells = [id.to_string()]
    for p in 1..<6 {
      cells.push(
        if read(row(p) + 2) == id {
          "U"
        } else if tagged(p).contains(id) {
          "T"
        } else {
          "·"
        },
      )
    }
    cells
  })
  table("matrix", rows, "")
}

///|
fn update(status : Int32) -> Unit {
  if status != 200 && status != 201 {
    text(
      "netnote",
      if status == 409 {
        t(
          "Conflict. Reload settings before retrying.", "配置冲突，请重新载入后再试。",
        )
      } else {
        t("Network update unavailable", "网络设置暂不可用")
      },
    )
    text(
      "health",
      if status == 409 {
        t("Settings changed", "配置已变化")
      } else {
        t("Update failed", "更新失败")
      },
    )
    if editor.port != 0 {
      text(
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
  text("health", t("Live", "实时"))
  let rows = []
  for p in 1..<6 {
    let base = row(p)
    let flags = read(base)
    let id = p.to_string()
    let mode = if (flags & 1) != 0 { "Trunk" } else { "Access" }
    let on = (flags & 2) != 0
    let label = if on { mode } else { t("Disabled", "已禁用") }
    socket("socket" + id, on, label)
    rows.push(["P" + id, ..Array::makei(5, n => number(base + 24 + n * 8))])
  }
  table("traffic", rows, "")
  matrix()
  let entries = []
  for i in 0..<64 {
    let offset = 324 + i * 10
    let p = read(offset)
    if p != 0 {
      entries.push([
        mac(offset + 4),
        read(offset + 2).to_string(),
        "P" + p.to_string(),
      ])
    }
  }
  table(
    "fdb",
    entries,
    t("No addresses learned yet", "暂无已学习的地址"),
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
    text(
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
    text(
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
  text(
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
    text("note", t("Saved to flash", "已保存到 Flash"))
  }
}

///|
fn main {
  mount(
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
  text("active", "VLAN " + read(base() + 7).to_string() + " · " + addr)
  text(
    "address",
    addr +
    (if (octet(base()) & 18) == 2 {
      " · " + current_name() + ".test"
    } else {
      ""
    }),
  )
  let rows = []
  for i in 0..<100 {
    let at = base() + 24 + 12 * i
    if read(at) != 0 {
      rows.push([
        ipv4(octet(at + 3)),
        mac(at + 4),
        read(at + 10).to_string() + t(" s", " 秒"),
      ])
    }
  }
  table("leases", rows, t("No active leases", "暂无有效租约"))
}

///|
fn load_network() -> Unit {
  editor.loaded = true
  editor.network_revision = revision()
  let flags = octet(base())
  for i in 0..<4 {
    let at = 964 + 1224 * i
    text(
      "scope-" + i.to_string(),
      "VLAN " +
      read(at + 7).to_string() +
      (if (octet(at) & 16) != 0 { t(" · Off", " · 未启用") } else { "" }),
    )
  }
  value("scope", editor.slot.to_string())
  for
    pair in [
      ("enabledScope", 16),
      ("manage", 8),
      ("autoip", 4),
      ("dhcp", 1),
      ("dns", 2),
    ] {
    value(pair.0, ((flags ^ 24) & pair.1).to_string())
  }
  value("lanip", ipv4(octet(base() + 1)))
  value("lanvid", read(base() + 7).to_string())
  value("first", ipv4(octet(base() + 2)))
  value("last", ipv4(octet(base() + 3)))
  value("ttl", read(base() + 5).to_string())
  value("hostname", current_name())
  sync_mode()
  text("netnote", "")
}

///|
fn submit_network() -> Unit {
  let parts = input("lanip").split(".").map(p => vid(p.to_owned())).to_array()
  guard parts.length() == 4 && parts.iter().all(x => x >= 0 && x < 256) else {
    text("netnote", t("Enter an IPv4 address.", "请输入 IPv4 地址。"))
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
        text(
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
    text(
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

///|
/// This compact table transport is limited to counters, addresses and fixed
/// labels. Never pass free-form input or translated prose as a cell.
fn table(id : String, rows : Array[Array[String]], empty : String) -> Unit {
  render_table(id, rows.map(cells => cells.join("\t")).join("\n"), empty)
}
