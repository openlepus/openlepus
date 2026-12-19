///|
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
pub(all) struct ProcessObservation {
  process : ProcessReading
  role : String?
}

///|
/// Status supplies memory in KiB and avoids publishing command-line secrets.
pub fn parse_process(text : String) -> ProcessReading? {
  let mut pid = None
  let mut parent = None
  let mut state = None
  let mut name = None
  let mut rss = None
  for line in text.split("\n") {
    guard line.split_once(":") is Some((key, value)) else { continue }
    let value = value.trim()
    match key {
      "Pid" => pid = Some(value.to_owned())
      "PPid" => parent = Some(value.to_owned())
      "State" => if !value.is_empty() { state = Some(value[:1].to_owned()) }
      "Name" =>
        name = Some(
          String::from_iter(
            value
            .iter()
            .map(c => if c < ' ' || c == '\u007f' { '?' } else { c }),
          ),
        )
      "VmRSS" => {
        guard value.split(" ").filter(s => !s.is_empty()).to_array()
          is [number, "kB"] else {
          continue
        }
        rss = Some(@string.parse_uint64(number)) catch { _ => None }
      }
      _ => ()
    }
  }
  guard pid is Some(pid) &&
    parent is Some(parent) &&
    state is Some(state) &&
    name is Some(name) else {
    return None
  }
  Some({ pid, parent, state, name, rss_kib: rss, })
}

///|
/// Collect live process observations independently of any text interface.
/// Processes that disappear or cannot be read are omitted; a failed procfs
/// directory read raises, so an unavailable snapshot is not an empty one.
/// Fail rather than return a partial snapshot beyond 4096 readable processes.
pub async fn collect_processes() -> Array[ProcessObservation] {
  let observations : Array[ProcessObservation] = []
  for entry in @fs.readdir("/proc", sort=true) {
    guard !entry.is_empty() && entry.iter().all(c => c >= '0' && c <= '9') else {
      continue
    }
    let text = proc_text("/proc/" + entry + "/status") catch {
      err if @async.is_being_cancelled() => raise err
      _ => continue
    }
    guard parse_process(text) is Some(p) else { continue }
    let role = try {
      let executable = @fs.realpath("/proc/" + entry + "/exe")
      let args = proc_text("/proc/" + entry + "/cmdline")
      process_role(executable, args)
    } catch {
      err if @async.is_being_cancelled() => raise err
      _ => None
    }
    guard observations.length() < 4096 else {
      fail("process observation limit exceeded")
    }
    observations.push({ process: p, role, })
  }
  observations
}

///|
async fn processes() -> Unit {
  let observations = collect_processes()
  println(table_row(["PID", "PPID", "RSS_KiB", "STATE", "NAME", "ROLE"]))
  for observation in observations {
    let p = observation.process
    let memory = optional_cell(p.rss_kib.map(n => n.to_string()))
    let role = optional_cell(observation.role)
    println(table_row([p.pid, p.parent, memory, p.state, p.name, role]))
  }
}

///|
/// Procfs size is zero. Read with an explicit bound and always close the fd.
async fn proc_text(path : String, limit~ : Int32 = 16384) -> String {
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  let buffer : Array[Byte] = Array::make(limit + 1, 0)
  let mut size = 0
  while size < buffer.length() {
    let count = file.read_into(buffer.mut_view(start=size))
    if count == 0 {
      break
    }
    size += count
  }
  guard size <= limit else { fail("proc reading too large") }
  @utf8.decode_lossy(Bytes::from_array(buffer[:size])[:])
}

///|
/// Only publish a known role from the canonical service binary.
pub fn process_role(executable : String, args : String) -> String? {
  match (executable, args.split("\u0000").to_array()) {
    ("/sbin/network" | "/sbin/manager", [path, ""]) if path == executable[:] =>
      return executable.strip_prefix("/sbin/").map(name => name.to_owned())
    ("/sbin/httpd" | "/sbin/dnsd" | "/sbin/dhcpd" | "/sbin/ntpd", [path, _, ..]) if path ==
      executable[:] =>
      return executable.strip_prefix("/sbin/").map(name => name.to_owned())
    _ => ()
  }
  guard executable == "/sbin/lepus" else { return None }
  guard args.split("\u0000").to_array() is [_, role, ..] else { return None }
  match role {
    "manager" | "network" | "httpd" | "dnsd" | "dhcpd" | "ntpd" =>
      Some(role.to_owned())
    _ => None
  }
}
