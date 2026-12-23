///|
pub fn stages(path : String) -> Array[Array[String]] {
  let firmware = match path {
    "Direct EFI" =>
      [
        ["slot"],
        ["kernel-read", "slot"],
        ["kernel-verified", "kernel-read"],
        ["archive-read", "kernel-verified"],
        ["archive-verified", "archive-read"],
        ["handoff", "archive-verified"],
      ]
    "EFI" => [["slot"], ["kernel-read", "slot"], ["handoff", "kernel-read"]]
    _ => []
  }
  [
    ..firmware,
    if firmware.is_empty() {
      ["linux"]
    } else {
      ["linux", "handoff"]
    },
    ["unpack", "linux"],
    ["initrd", "unpack"],
    ["init", "initrd"],
    ["pid1", "init"],
    ["owner", "pid1"],
    ["ports", "owner"],
    ["settings", "owner"],
    ["wan", "ports", "settings"],
    ["route", "wan"],
    ["lan", "ports", "settings"],
    ["policy", "ports", "settings"],
    ["forwarding-enabled", "route", "lan", "policy"],
    ["forwarded", "forwarding-enabled"],
    ["dhcp-dns", "lan", "policy"],
    ["https", "lan", "policy"],
    ["routing", "forwarding-enabled", "dhcp-dns", "https"],
  ]
}

///|
#export_name("stage_list")
pub fn stage_list(path : String) -> String {
  Json::array(stages(path).map(row => Json::array(row.map(str)))).stringify()
}

///|
fn banner(line : String) -> String {
  match line.split(" ").to_array() {
    ["startup", name] if name
      is ("owner"
      | "ports"
      | "settings"
      | "wan"
      | "route"
      | "lan"
      | "policy"
      | "forwarding-enabled"
      | "dhcp-dns"
      | "https") => return name.to_owned()
    _ => ()
  }
  if line == "init: ready pid=1" {
    return "pid1"
  }
  if line.has_prefix("routing ready ") {
    return "routing"
  }
  for
    (pattern, stage) in [
      ("OpenLepus EFI: checking slot A trial=0", "slot"),
      ("OpenLepus EFI: selected slot A", "slot"),
      ("OpenLepus EFI: kernel read", "kernel-read"),
      ("OpenLepus: kernel read", "kernel-read"),
      ("OpenLepus EFI: kernel verified", "kernel-verified"),
      ("OpenLepus EFI: archive read", "archive-read"),
      ("OpenLepus EFI: archive verified", "archive-verified"),
      ("OpenLepus EFI: start slot A trial=0", "handoff"),
      ("OpenLepus EFI: Linux EFI stub", "handoff"),
      ("Booting Linux on physical CPU", "linux"),
      ("Unpacking initramfs", "unpack"),
      ("Freeing initrd memory", "initrd"),
      ("Run /init as init process", "init"),
      ("Run /observer as init process", "init"),
    ] {
    if line.contains(pattern) {
      return stage
    }
  }
  ""
}

///|
struct Forwarding {
  mut seq : Int64
  mut down : Bool
  mut start : Double
  mut marks : Map[String, Int32]
}

///|
#export_name("new_forwarding")
pub fn new_forwarding() -> Forwarding {
  { seq: 0L, down: false, start: 0.0, marks: {}, }
}

///|
#export_name("begin_boot")
pub fn begin_boot(t : Forwarding, phase : String, start : Double) -> Unit {
  t.start = start
  t.marks = {}
  if phase == "warm" {
    t.down = false
  }
}

///|
#export_name("connected")
pub fn connected(t : Forwarding) -> Bool {
  t.marks.contains("forwarded") && !t.down
}

///|
/// Sequence numbers span boots. A client loss must precede a fresh reply.
#export_name("observe")
pub fn observe(
  t : Forwarding,
  role : String,
  line : String,
  now : Double,
) -> String {
  let name = match role {
    "router" => banner(line)
    "client" => {
      guard line.split(" ").to_array() is ["forwarding", state, n] &&
        state is ("up" | "down") &&
        decimal(n, 19) &&
        !n.has_prefix("0") else {
        return ""
      }
      let seq = @string.parse_int64(n, radix=10) catch { _ => return "" }
      if seq <= t.seq {
        return ""
      }
      t.seq = seq
      let recovered = t.down && state == "up"
      t.down = state == "down"
      if !recovered || !t.marks.contains("pid1") {
        return ""
      }
      "forwarded"
    }
    _ => return ""
  }
  if name == "" || t.marks.contains(name) {
    return ""
  }
  let ms = @math.floor(now - t.start + 0.5).to_int()
  t.marks[name] = ms
  Json::array([str(name), number(ms)]).stringify()
}

///|
fn cell(values : Array[Int32], total : Int32) -> String {
  if values.is_empty() {
    return "—"
  }
  values.sort()
  if total == 1 {
    return values[0].to_string()
  }
  let n = values.length()
  let count = if n == total { "" } else { " (\{n}/\{total})" }
  "\{values[(n-1)/2]} / \{values[(95*n-1)/100]}\{count}"
}

///|
pub fn summary(path : String, rows : Json, profile : String) -> String raise {
  let data : Array[(String, Map[String, Int32])] = @json.from_json(rows)
  forwarding_summary(path, data, profile)
}

///|
pub fn forwarding_summary(
  path : String,
  data : Array[(String, Map[String, Int32])],
  profile : String,
) -> String {
  let groups = ["cold", "warm"].map(phase => {
    data.filter(row => row.0 == phase).map(row => row.1)
  })
  let lines = [
    "### Wired forwarding in ms · " + profile,
    "",
    "Cold starts (n=\{groups[0].length()}) use QEMU launch. Warm starts (n=\{groups[1].length()}) start when a software restart is requested.",
    "The fixed-address client checks a translated round trip every 50 ms. Δ starts at the latest listed prerequisite. A dash indicates missing or out-of-order evidence.",
  ]
  if groups.any(g => g.length() > 1) {
    lines.push(
      "Repeated samples show nearest-rank p50 / p95. Parentheses give partial sample counts. With fewer than 20 samples, p95 is the maximum.",
    )
  }
  lines.append([
    "", "| Milestone | Δ from | Cold | Cold Δ | Warm | Warm Δ |", "| --- | --- | ---: | ---: | ---: | ---: |",
  ])
  for stage in stages(path) {
    let name = stage[0]
    let deps = stage[1:].to_owned()
    let cells = [name, if deps.is_empty() { "start" } else { deps.join(", ") }]
    for group in groups {
      let times = []
      let intervals = []
      for boot in group {
        guard boot.get(name) is Some(at) else { continue }
        times.push(at)
        let mut start = 0
        let mut complete = true
        for dep in deps {
          guard boot.get(dep) is Some(value) else {
            complete = false
            break
          }
          if value > start {
            start = value
          }
        }
        if complete && at >= start {
          intervals.push(at - start)
        }
      }
      cells.append([
        cell(times, group.length()),
        cell(intervals, group.length()),
      ])
    }
    lines.push("| " + cells.join(" | ") + " |")
  }
  lines.join("\n") + "\n\n"
}

///|
#export_name("summary_json")
pub fn summary_json(path : String, rows : String, profile : String) -> String {
  summary(path, @json.parse(rows), profile) catch {
    _ => abort("invalid forwarding measurements")
  }
}

///|
pub fn forwarding_times(t : Forwarding) -> Map[String, Int32] {
  t.marks.copy()
}
