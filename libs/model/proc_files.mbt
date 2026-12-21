///|
/// One listing and six readable procfs files. Only these selectors cross HTTP.
#derive(Eq, Debug)
pub(all) enum ProcSource {
  Directory
  Uptime
  Memory
  Statistics
  Filesystems
  Interfaces
  Routes
}

///|
pub fn ProcSource::all() -> Array[ProcSource] {
  [Directory, Uptime, Memory, Statistics, Filesystems, Interfaces, Routes]
}

///|
pub fn ProcSource::path(self : ProcSource) -> String {
  match self {
    Directory => "/proc"
    Uptime => "/proc/uptime"
    Memory => "/proc/meminfo"
    Statistics => "/proc/stat"
    Filesystems => "/proc/filesystems"
    Interfaces => "/proc/1/net/dev"
    Routes => "/proc/1/net/route"
  }
}

///|
pub fn ProcSource::key(self : ProcSource) -> String {
  match self {
    Directory => "directory"
    Uptime => "uptime"
    Memory => "memory"
    Statistics => "statistics"
    Filesystems => "filesystems"
    Interfaces => "interfaces"
    Routes => "routes"
  }
}

///|
pub const PROC_PREFIX : String = "/api/v1/diagnostics/proc/"

///|
pub fn ProcSource::from_target(target : String) -> ProcSource? {
  for source in ProcSource::all() {
    if target == PROC_PREFIX + source.key() {
      return Some(source)
    }
  }
  None
}

///|
pub fn ProcSource::file(path : String) -> ProcSource? {
  for source in ProcSource::all() {
    if source != Directory && source.path() == path {
      return Some(source)
    }
  }
  None
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum ProcReading {
  Content(String)
  Limited(String)
  Missing
  Denied
  Oversized
  Unavailable
}

///|
pub fn ProcReading::decode(body : String) -> ProcReading raise {
  @json.from_json(@json.parse(body, reject_duplicate_keys=true))
}

///|
pub fn last_lines(text : String, count : Int32) -> String {
  guard count > 0 else { return "" }
  let lines = text.split("\n").to_array()
  let end = if text.has_suffix("\n") {
    lines.length() - 1
  } else {
    lines.length()
  }
  let start = (end - count).max(0)
  lines[start:end].join("\n")
}
