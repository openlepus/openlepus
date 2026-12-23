///|
#export_name("log_level")
pub fn log_level(value : String) -> String {
  match value {
    "off" | "info" | "error" | "debug" => value
    _ => ""
  }
}

///|
struct Steps {
  level : String
  area : String
  events : Array[String]
  mut dropped : Int32
  mut finished : Bool
}

///|
#export_name("new_steps")
pub fn new_steps(level : String, area : String) -> Steps {
  {
    level,
    area,
    events: [],
    dropped: 0,
    finished: level == "off" || !(area is ("firmware" | "rescue" | "services")),
  }
}

///|
pub fn mark(
  t : Steps,
  ms : Int32,
  label : String,
  values : Array[Json],
) -> Unit {
  guard !t.finished &&
    label.length() > 0 &&
    label.length() <= 40 &&
    label[0] is ('a'..<='z') &&
    label.iter().all(c => c is ('a'..<='z' | '0'..<='9' | '-')) &&
    values.length() <= 3 else {
    return
  }
  if t.events.length() == 24 {
    ignore(t.events.remove(0))
    t.dropped += 1
  }
  let suffix = if values.is_empty() {
    ""
  } else {
    "=" + values.map(count).join(",")
  }
  t.events.push("\{ms}:\{label}\{suffix}")
}

///|
#export_name("mark_json")
pub fn mark_json(
  t : Steps,
  ms : Int32,
  label : String,
  values : String,
) -> Unit {
  let args = @json.parse(values) catch { _ => return }
  if args is Array(items) {
    mark(t, ms, label, items)
  }
}

///|
#export_name("finish_steps")
pub fn finish_steps(t : Steps, ms : Int32, outcome : String) -> String {
  if t.finished {
    return ""
  }
  t.finished = true
  if outcome == "ok" && t.level == "error" {
    return ""
  }
  let summary = "\{t.area} \{outcome} \{ms}ms"
  if outcome == "ok" && t.level == "info" {
    return summary
  }
  summary + " dropped=\{t.dropped} ms " + t.events.join(" ")
}

///|
#export_name("slot_line")
pub fn slot_line(line : String) -> String {
  for prefix in ["OpenLepus EFI: selected slot ", "OpenLepus EFI: start slot "] {
    if line.has_prefix(prefix) && line.length() > prefix.length() {
      return match line[prefix.length()] {
        'A' => "slot-a"
        'B' => "slot-b"
        'R' => "slot-r"
        _ => ""
      }
    }
  }
  if line.has_prefix("reboot: Restarting") {
    return "reboot"
  }
  match line {
    "update: writing inactive slot" => "write-start"
    "update: first block durable" => "first-block-durable"
    "init: unconfirmed trial expired" => "trial-expired"
    "lwIP assertion" => "lwip-assertion"
    "SNP TX timeout" => "snp-tx-timeout"
    "OpenLepus Rescue: fatal error" => "rescue-fatal"
    _ => ""
  }
}

///|
#export_name("slot_http")
pub fn slot_http(kind : String, url : String) -> String {
  if url.has_suffix("/api/v1/update") {
    return match kind {
      "request" => "update-request"
      "requestfailed" => "update-failed"
      "response" => "update-http"
      _ => ""
    }
  }
  if kind == "response" && url.has_suffix("/api/v1/restart") {
    "restart-http"
  } else {
    ""
  }
}

///|
struct Progress {
  mut previous : String
}

///|
#export_name("new_progress")
pub fn new_progress() -> Progress {
  { previous: "", }
}

///|
/// Coalesced frames may skip the exact twenty-percent milestone.
#export_name("slot_frame")
pub fn slot_frame(t : Progress, payload : String) -> String {
  let frame = @json.parse(payload) catch { _ => return "" }
  let stage = match frame {
    { "type": "unavailable", .. } => str("Unavailable")
    { "type": "progress", "stage": v, .. } => v
    { "data": { "system.maintenance": v, .. }, .. } => v
    _ => return ""
  }
  let value = match stage {
    ["Writing", { "percent": Number(n, ..), .. }, ..] if n >= 0.0 &&
      n <= 100.0 &&
      n == @math.floor(n) => "write-frame=" + n.to_int().to_string()
    String(name) if name
      is ("Receiving" | "Verifying" | "Restarting" | "Idle" | "Unavailable") =>
      name.to_lower()
    _ => return ""
  }
  let bucket = if value.has_prefix("write-frame=") {
    let n = @string.parse_int(value[12:], radix=10) catch { _ => return "" }
    (n / 20).to_string()
  } else {
    value
  }
  if bucket == t.previous {
    return ""
  }
  t.previous = bucket
  value
}
