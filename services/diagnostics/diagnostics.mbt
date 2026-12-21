///|
#derive(Eq)
pub(all) enum Diagnostic {
  Help
  Status
  MediaStatus
  Uptime
  Free
  Processes
  Version
  KernelLog
  DiskSpace(String)
  Files(String, String)
  ServiceStatus
  Logs
  Sockets
  Network(String)
  Ping(String)
  Nslookup(String, String?)
}

///|
/// A completed probe with no reply is different from an I/O failure.
pub suberror DiagnosticError {
  NoReply(String)
  MediaFailure(String)
}

///|
/// Leave service admission and even partial WAN callbacks to the role dispatcher.
pub fn select(args : Array[String], get : (String) -> String?) -> Diagnostic? {
  guard !@roles.has_wan_callback(get) else { return None }
  if args is [_, "status", "media"] {
    return Some(MediaStatus)
  }
  if args is [_, "service", "status"] {
    return Some(ServiceStatus)
  }
  if args is [_, "ls", "/proc"] {
    return Some(Files("ls", "/proc"))
  }
  if args is [_, "cat" | "tail" as op, path] {
    guard diagnostic_path(path) else { return None }
    return Some(Files(op, path))
  }
  if args is [_, "ip", "link" | "addr" | "route" | "neigh" as kind] {
    return Some(Network(kind))
  }
  if args is [_, "ping", target] {
    guard numeric_ipv4_argument(target) else { return None }
    return Some(Ping(target))
  }
  if args is [_, "nslookup", name, .. rest] {
    guard name.length() is (1..<=254) else { return None }
    match rest {
      [] => return Some(Nslookup(name, None))
      [resolver] if numeric_ipv4_argument(resolver) =>
        return Some(Nslookup(name, Some(resolver)))
      _ => return None
    }
  }
  if args is [_, "df", path] {
    guard @filesystems.valid_disk_path(path) else { return None }
    return Some(DiskSpace(path))
  }
  guard args is [_, command] else { return None }
  match command {
    "help" => Some(Help)
    "status" => Some(Status)
    "uptime" => Some(Uptime)
    "free" => Some(Free)
    "ps" => Some(Processes)
    "version" => Some(Version)
    "dmesg" => Some(KernelLog)
    "df" => Some(DiskSpace("/"))
    "ls" => Some(Files("ls", "/proc"))
    "logs" => Some(Logs)
    "ss" => Some(Sockets)
    _ => None
  }
}

///|
/// Both network commands use the same bounded numeric-only argument grammar.
/// The actual address parser validates octets when the operation runs.
fn numeric_ipv4_argument(value : String) -> Bool {
  value.length() is (1..<=15) && value.iter().all(c => c is ('0'..<='9' | '.'))
}

///|
pub async fn run(command : Diagnostic) -> Unit {
  match command {
    Help =>
      println(
        "Commands: help, status [media], uptime, free, ps, version, dmesg, df [path], ls [/proc], cat path, tail path, service status, service restart manager|network|httpd|ntpd|lan-dhcpd|lan-dnsd, logs, ss, ip, ping, nslookup",
      )
    MediaStatus => {
      let media = @media_probe.installed()
      if media is (Unavailable | Unreadable | Missing) {
        raise MediaFailure(media.code())
      }
      println("Installation media (read-only sample): " + media.code())
    }
    Processes => processes()
    Version => println(release_text(@router.installed_release()))
    KernelLog => kernel_messages()
    DiskSpace(path) => disk_space(path)
    Files(op, path) => files(op, path)
    ServiceStatus => service_status()
    Logs => logs()
    Sockets => socket_status()
    Network(kind) => network(kind)
    Ping(target) => ping_with(target, @icmp.probe)
    Nslookup(name, resolver) => nslookup(name, resolver)
    Uptime => println("Uptime: \{@metrics.uptime_seconds()} s")
    Status | Free => {
      let sample = @metrics.collect()
      if command == Status {
        println("Executable: \{@fs.realpath("/proc/self/exe")}")
        println("Uptime: \{sample.uptime_seconds} s")
      }
      println("Memory total: \{sample.memory_total_bytes} bytes")
      println("Memory available: \{sample.memory_available_bytes} bytes")
    }
  }
}

///|
async fn ping_with(
  target : String,
  probe : async (String) -> @icmp.ProbeResult,
) -> Unit {
  match probe(target) {
    Reply(elapsed) => println("Reply from \{target}: \{elapsed} ms")
    NoReply => raise NoReply(target)
  }
}

///|
fn release_text(release : String?) -> String {
  match release {
    Some(label) => "OpenLepus " + label
    None => "OpenLepus (release unavailable)"
  }
}
