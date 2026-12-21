///|
#derive(Eq, Debug)
pub(all) struct ProcessReading {
  pid : String
  parent : String
  state : String
  name : String
  rss_kib : UInt64?
}

///|
/// Public process observation without command-line contents or credentials.
/// A missing role means that the executable or its canonical role could not
/// be established; it does not establish that the process is not a service.
#derive(Eq, Debug)
pub(all) struct ProcessObservation {
  process : ProcessReading
  role : String?
}

///|
/// A bounded, point-in-time observation. It contains no command lines.
#derive(Eq, Debug)
pub(all) struct ProcessSnapshot {
  processes : Array[ProcessObservation]
}

///|
pub const PROCESS_LIMIT : Int32 = 4096

///|
pub const PROCESSES_PATH : String = "/api/v1/processes"

///|
fn process_id_valid(value : String) -> Bool {
  !value.is_empty() &&
  value.length() <= 10 &&
  value.iter().all(c => c.is_ascii_digit())
}

///|
fn process_valid(item : ProcessObservation) -> Bool {
  let p = item.process
  process_id_valid(p.pid) &&
  process_id_valid(p.parent) &&
  p.state.length() == 1 &&
  p.state.iter().all(c => c.is_ascii_alphabetic()) &&
  p.name.length() <= 64 &&
  p.name.iter().all(c => c >= ' ' && c != '\u007f') &&
  (
    item.role is None ||
    item.role
    is Some("manager" | "network" | "httpd" | "dnsd" | "dhcpd" | "ntpd")
  )
}

///|
pub fn ProcessSnapshot::encode(self : ProcessSnapshot) -> String raise {
  guard self.processes.length() <= PROCESS_LIMIT &&
    self.processes.iter().all(process_valid) else {
    fail("invalid process snapshot")
  }
  let rows = self.processes.map(item => {
    let p = item.process
    let row : Json = {
      "pid": Json::string(p.pid),
      "parent": Json::string(p.parent),
      "state": Json::string(p.state),
      "name": Json::string(p.name),
      "rss_kib": match p.rss_kib {
        Some(value) => Json::string(value.to_string())
        None => Json::null()
      },
      "role": match item.role {
        Some(value) => Json::string(value)
        None => Json::null()
      },
    }
    row
  })
  let json : Json = { "processes": Json::array(rows) }
  let body = json.stringify()
  guard @utf8.encode(body).length() <= 1048576 else {
    fail("process response too large")
  }
  body
}

///|
pub fn ProcessSnapshot::decode(text : String) -> ProcessSnapshot raise {
  guard text.length() <= 1048576 && @utf8.encode(text).length() <= 1048576 else {
    fail("process response too large")
  }
  let data = @json.parse(text, reject_duplicate_keys=true)
  guard data is { "processes": Array(rows), .. } &&
    rows.length() <= PROCESS_LIMIT else {
    fail("invalid process response")
  }
  let processes = rows.map(row => {
    guard row
      is {
        "pid": String(pid),
        "parent": String(parent),
        "state": String(state),
        "name": String(name),
        "rss_kib": rss,
        "role": role,
        ..
      } else {
      fail("invalid process entry")
    }
    let memory = match rss {
      Null => None
      String(value) if !value.is_empty() &&
        value.iter().all(c => c.is_ascii_digit()) =>
        Some(@string.parse_uint64(value))
      _ => fail("invalid process memory")
    }
    let role = match role {
      Null => None
      String(value) => Some(value)
      _ => fail("invalid process role")
    }
    let item : ProcessObservation = {
      process: { pid, parent, state, name, rss_kib: memory, },
      role,
    }
    guard process_valid(item) else { fail("invalid process entry") }
    item
  })
  { processes, }
}
