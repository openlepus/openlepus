///|
extern "C" fn sysconf(name : Int32) -> Int64 = "sysconf"

///|
const SC_CLK_TCK = 2

///|
// Linux appends guest time, already counted in user and nice.
fn cpu(buf : String) -> (Int64, Int64, Int64)? {
  guard buf.split_once("\n") is Some((line, _)) &&
    line.strip_prefix("cpu ") is Some(row) else {
    return None
  }
  let ticks = row
    .split(" ")
    .filter(s => !s.is_empty())
    .take(8)
    .map(s => @string.parse_int64(s, radix=10) catch { _ => -1 })
    .to_array()
  guard ticks is [user, nice, system, idle, io, irq, soft, steal] &&
    ticks.all(n => n >= 0) else {
    return None
  }
  Some((user + nice + system + irq + soft + steal, idle, io))
}

///|
fn system_stats(seq : Int32) -> Unit {
  guard @proc.text("/proc/stat", 16384) is Some(buf) else { die("cpu stats") }
  guard cpu(buf) is Some((busy, idle, io)) else { die("cpu fields") }
  let created = @proc.field(buf, "processes ")
  println(
    "X3 sys \{seq} \{@proc.now()} \{busy} \{idle} \{io} \{created} \{sysconf(SC_CLK_TCK)}",
  )
}

///|
// Report role flags and pool end only. Never print raw arguments.
fn roles(exe : String, raw : Bytes) -> (Int32, Int32)? {
  match exe {
    "/router" =>
      match raw {
        b"/router\x00" => Some((0, 0))
        b"/router\x00httpd\x0010.42.0.1\x00" => Some((8, 0))
        _ => None
      }
    "/usr/sbin/lepus-dhcpd" => {
      let prefix = b"/usr/sbin/lepus-dhcpd\x00--pid-file=/run/dhcp.pid\x00eth0\x00" +
        b"10.42.0.1\x00255.255.255.0\x0010.42.0.100\x00"
      match raw.strip_prefix(prefix) {
        Some(b"10.42.0.150\x00") => Some((1, 150))
        Some(b"10.42.0.160\x00") => Some((1, 160))
        _ => None
      }
    }
    "/usr/sbin/lepus-dnsd" => {
      let command = b"/usr/sbin/lepus-dnsd\x00--pid-file=/run/dns.pid\x00eth0\x00" +
        b"10.42.0.1\x00board\x00192.0.2.1\x00eth1\x00"
      if raw == command {
        Some((2, 0))
      } else {
        None
      }
    }
    "/usr/sbin/dnsmasq" => {
      guard @proc.args(raw) is Some(args) else { return None }
      let mut flags = 0
      let mut last = 0
      for arg in args {
        if arg == "--txt-record=ready.openlepus.test,wired" {
          flags = flags | 2
        } else if arg == "--port=0" {
          flags = flags | 4
        } else if arg.strip_prefix("--dhcp-range=10.42.0.100,10.42.0.")
          is Some(range) &&
          range.split_once(",") is Some((end, _)) {
          flags = flags | 1
          last = @string.parse_int(end, radix=10) catch { _ => return None }
        }
      }
      Some((flags, last))
    }
    _ => Some((0, 0))
  }
}

///|
fn snapshot(seq : Int32) -> Unit {
  guard @proc.text("/proc/meminfo", 8192) is Some(mem) else { die("meminfo") }
  let total = @proc.field(mem, "MemTotal:")
  let available = @proc.field(mem, "MemAvailable:")
  let cached = @proc.field(mem, "Cached:")
  println("X3 mem \{seq} \{@proc.now()} \{total} \{available} \{cached}")
  let dhcp = @proc.pidfile("/run/dhcp.pid")
  let dns = @proc.pidfile("/run/dns.pid")
  let https = @proc.pidfile("/run/https.pid")
  guard dhcp >= 0 && dns >= 0 && https > 1 else { die("pidfile") }
  println("X3 workers \{seq} \{dhcp} \{dns} \{https}")
  let pids = @proc.pids() catch { _ => die("proc") }
  for pid in pids {
    guard @proc.exe(pid) is Some(exe) &&
      @proc.text(@proc.path(pid, "status"), 8192) is Some(status) else {
      continue
    }
    let rss = @proc.field(status, "VmRSS:")
    let hwm = @proc.field(status, "VmHWM:")
    let vcs = @proc.field(status, "voluntary_ctxt_switches:")
    let threads = @proc.field(status, "Threads:")
    let kib = @proc.pss(pid)
    guard (@proc.stat(pid) catch { _ => die("stat") }) is Some(task) else {
      continue
    }
    let cmd = @proc.read(@proc.path(pid, "cmdline"), 8192)
    // A helper between fork and exec still has its parent's command.
    if task.parent != 1 &&
      (exe == "/network" || (exe == "/router" && cmd == Some(b"/router\x00"))) {
      continue
    }
    let len = cmd.map(b => b.length()).unwrap_or(-1)
    guard roles(exe, cmd.unwrap_or(b"")) is Some((flags, last)) else {
      die("provider command")
    }
    if pid == https {
      guard @proc.credentials(status, 65534) &&
        @proc.field(status, "NoNewPrivs:") == 1 else {
        die("HTTPS privileges")
      }
    }
    println(
      "X3 proc \{seq} \{pid} \{task.start} \{exe} \{rss} \{hwm} \{kib} \{task.ticks} \{vcs} \{threads} \{flags} \{last} \{len} \{task.parent}",
    )
  }
  guard dhcp == @proc.pidfile("/run/dhcp.pid") &&
    dns == @proc.pidfile("/run/dns.pid") &&
    https == @proc.pidfile("/run/https.pid") else {
    die("worker changed")
  }
  for
    file in ["/run/rules", "/run/wan.servers", "/run/leases", "/state/settings"] {
    println("X3 file \{seq} \{file} \{@proc.file_size(file)}")
  }
}
