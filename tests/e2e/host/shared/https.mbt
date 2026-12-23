///|
fn pid(line : String, prefix : String) -> String? {
  guard line.has_prefix(prefix) else { return None }
  let tail = line[prefix.length():]
  if decimal(tail, 7) && !tail.has_prefix("0") {
    Some(tail.to_owned())
  } else {
    None
  }
}

///|
struct Roles {
  embedded : Bool
  managers : Array[String]
  workers : Array[String]
  mut ready : Int32
}

///|
#export_name("new_roles")
pub fn new_roles(embedded : Bool) -> Roles {
  { embedded, managers: [], workers: [], ready: 0, }
}

///|
#export_name("role_line")
pub fn role_line(t : Roles, line : String) -> Unit {
  let worker = if t.embedded {
    "/sbin/httpd httpd pid="
  } else {
    "/router httpd pid="
  }
  if pid(line, "init: started pid=") is Some(id) {
    t.managers.push(id)
  }
  if pid(line, worker) is Some(id) {
    t.workers.push(id)
  }
  if line == "https ready" {
    t.ready += 1
  }
}

///|
#export_name("role_report")
pub fn role_report(t : Roles) -> String {
  guard t.managers is [manager] &&
    t.workers is [worker] &&
    t.ready == 1 &&
    manager != "1" &&
    worker != "1" &&
    manager != worker else {
    return ""
  }
  "manager pid=\{manager} httpd pid=\{worker}"
}

///|
struct Https {
  expected : Bool
  mut stage : Int32
  mut serial_count : Int32
  mut attached : Bool
  mut read : String
  mut written : String
  pids : Map[String, String]
  events : Array[String]
}

///|
#export_name("new_https")
pub fn new_https(expected : Bool) -> Https {
  {
    expected,
    stage: -1,
    serial_count: 0,
    attached: false,
    read: "?",
    written: "?",
    pids: {},
    events: [],
  }
}

///|
#export_name("proxy")
pub fn proxy(t : Https) -> Bool {
  t.stage == 5
}

///|
fn stage_index(line : String) -> Int32 {
  match line.split(" ").to_array() {
    ["OLHTTPS", "stage=accept"] => 0
    ["OLHTTPS", "stage=tls"] => 1
    ["OLHTTPS", "stage=request"] => 2
    ["OLHTTPS", "stage=upstream"] => 3
    ["OLHTTPS", stage, status] if status.length() == 10 &&
      status.has_prefix("status=") &&
      status[7] is ('1'..<='5') &&
      decimal(status[7:], 3) =>
      match stage {
        "stage=response" => 4
        "stage=complete" => 5
        _ => -1
      }
    _ => -1
  }
}

///|
fn serial_event(t : Https, line : String) -> String {
  match line {
    "init: ready pid=1" => {
      t.pids.clear()
      "pid1"
    }
    "init: reboot" => "reboot"
    "init: poweroff" => "poweroff"
    "OpenLepus OS  manager ready" => "http-listener"
    "https ready" => "https-ready"
    "startup https" => "https"
    _ => {
      if line.split(" ").to_array() is ["routing", "ready", wan, lan] &&
        wan.has_prefix("wan=eth") &&
        lan.has_prefix("lan=eth") &&
        decimal(wan[7:], 2) &&
        decimal(lan[7:], 2) {
        return "routing"
      }
      for
        (prefix, role) in [
          ("init: started pid=", "manager"),
          ("init: owner pid=", "owner"),
          ("/router httpd pid=", "proxy"),
          ("/sbin/httpd httpd pid=", "proxy"),
        ] {
        if pid(line, prefix) is Some(id) {
          t.pids[id] = role
          return role + "=" + id
        }
      }
      if line.split_once(" status=") is Some((head, status)) &&
        decimal(status, 3) &&
        pid(head.to_owned(), "init: reaped pid=") is Some(id) &&
        t.pids.get(id) is Some(role) {
        t.pids.remove(id)
        return "\{role}-exit=\{status}"
      }
      ""
    }
  }
}

///|
/// Unknown serial lines never enter the log. Proxy stages have their own budget.
pub fn serial(t : Https, line : String, ms : Int32) -> Unit {
  serial_clock(t, line, () => ms)
}

///|
#cfg(target="js")
#export_name("serial")
pub fn serial_js(t : Https, line : String, clock : () -> Int32) -> Unit {
  serial_clock(t, line, clock)
}

///|
fn serial_clock(t : Https, line : String, clock : () -> Int32) -> Unit {
  if line.length() > 180 {
    return
  }
  let index = stage_index(line)
  if t.expected && index >= 0 {
    if index > t.stage {
      t.stage = index
      t.events.push("\{clock()}:\{line}")
    }
    return
  }
  if t.serial_count >= 16 {
    return
  }
  let event = serial_event(t, line)
  if event != "" {
    t.events.push("\{clock()}:\{event}")
    t.serial_count += 1
    if t.serial_count == 16 {
      t.events.push("\{clock()}:serial-limit")
    }
  }
}

///|
#export_name("attach")
pub fn attach(t : Https, ms : Int32) -> Bool {
  if t.attached {
    return false
  }
  t.attached = true
  t.events.push("\{ms}:request")
  true
}

///|
fn reason(value : Json) -> String {
  match value {
    String(tag) if tag
      is ("ok"
      | "cancelled"
      | "timeout"
      | "aborted"
      | "incomplete"
      | "status"
      | "close") => tag
    { "message": "admin timeout", .. } => "timeout"
    { "message": "incomplete response", .. } => "incomplete"
    { "code": String(code), .. } if code
      is ("ECONNRESET"
      | "ECONNREFUSED"
      | "EPIPE"
      | "ETIMEDOUT"
      | "ECONNABORTED"
      | "ERR_SSL_TLSV1_ALERT_INTERNAL_ERROR"
      | "ERR_SSL_SSLV3_ALERT_HANDSHAKE_FAILURE"
      | "ERR_SSL_UNEXPECTED_EOF_WHILE_READING"
      | "ERR_TLS_CERT_ALTNAME_INVALID"
      | "ERR_STREAM_PREMATURE_CLOSE"
      | "HPE_INVALID_EOF_STATE"
      | "CERT_HAS_EXPIRED"
      | "ERR_ASSERTION") => {
      if value is { "message": "socket hang up", .. } {
        return code + "/hangup"
      }
      if value is { "syscall": String(call), .. } &&
        call is ("connect" | "read" | "write") {
        return code + "/" + call
      }
      code
    }
    _ => "unknown"
  }
}

///|
fn count(value : Json) -> String {
  guard value is Number(n, ..) &&
    n >= 0.0 &&
    n <= 9007199254740991.0 &&
    @math.floor(n) == n else {
    return "?"
  }
  n.to_int64().to_string()
}

///|
pub fn client(
  t : Https,
  ms : Int32,
  event : String,
  value : Json,
  read : Json,
  written : Json,
) -> Unit {
  guard t.attached else { return }
  let label = match event {
    "socket"
    | "connect"
    | "finish"
    | "timeout"
    | "EOF"
    | "req-close"
    | "res-close"
    | "socket-close"
    | "req-close-error"
    | "res-close-error"
    | "socket-close-error" => event
    "secureConnect" =>
      "secureConnect=" +
      (match value {
        String(v) if v is ("TLSv1.2" | "TLSv1.3") => v
        _ => "?"
      })
    "response" => "response=" + count(value)
    "aborted" | "end" =>
      event + " complete=" + (value == Json::boolean(true)).to_string()
    "req-error" | "res-error" | "socket-error" => event + "=" + reason(value)
    _ => return
  }
  t.read = count(read)
  t.written = count(written)
  t.events.push("\{ms}:\{label}")
}

///|
#export_name("client_event")
pub fn client_event(
  t : Https,
  ms : Int32,
  event : String,
  args : String,
) -> Unit {
  let data = @json.parse(args) catch { _ => return }
  if data is [value, read, written] {
    client(t, ms, event, value, read, written)
  }
}

///|
fn version(raw : String) -> String {
  let parts = raw.split(".").to_array()
  guard parts is [a, b, c, ..] && decimal(a, 3) && decimal(b, 3) else {
    return "unknown"
  }
  let mut size = 0
  while size < c.length() && size < 3 && c[size] is ('0'..<='9') {
    size += 1
  }
  if size == 0 {
    return "unknown"
  }
  "\{a}.\{b}.\{c[:size]}"
}

///|
pub fn https_report(
  t : Https,
  outcome : Json,
  node : String,
  ssl : String,
) -> String {
  let state = if t.expected { proxy(t).to_string() } else { "off" }
  "HTTPS \{reason(outcome)} node=\{version(node)} openssl=\{version(ssl)} proxy=\{state} bytesRead=\{t.read} bytesWritten=\{t.written} ms " +
  t.events.join(" ")
}

///|
#export_name("report_json")
pub fn report_json(
  t : Https,
  outcome : String,
  node : String,
  ssl : String,
) -> String {
  https_report(t, @json.parse(outcome) catch { _ => Json::null() }, node, ssl)
}

///|
pub fn native_report(t : Https, passed : Bool) -> String {
  "HTTPS curl passed=\{passed} proxy=\{proxy(t)} ms " + t.events.join(" ")
}
