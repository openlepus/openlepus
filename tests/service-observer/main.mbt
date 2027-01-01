///|
/// Independent of the launcher's role and permission checks. The fixture
/// controls cannot change a real provider or its reference peer.
#derive(Eq)
priv enum Profile {
  Fixtures
  Direct
  Dhcp
  Dns
  Native
}

///|
fn profile(layout : Bytes, services : String?) -> Profile? {
  match (layout, services) {
    (b"separate" | b"family" | b"single", None | Some("combined")) =>
      Some(Fixtures)
    (b"separate-init" | b"family-init" | b"single-init", None | Some("combined")
    ) => Some(Direct)
    (b"single", Some("dhcp")) => Some(Dhcp)
    (b"single", Some("dns")) => Some(Dns)
    (b"single" | b"single-lan", Some("native")) => Some(Native)
    _ => None
  }
}

///|
const NETWORK = 1

///|
const MANAGER = 2

///|
const DHCP = 3

///|
const DNS = 4

///|
const HTTPS = 5

///|
const NTP = 6

///|
priv enum Command {
  Snapshot(Bool)
  WiredPath
  Recovery
  Trial
  DisableForwarding
  Interrupt(Int32)
  Intent
  Reboot
  Wan
  DnsStatus
  Duplicate
}

///|
fn Profile::command(
  self : Profile,
  line : Bytes,
  supervised~ : Bool = false,
) -> Command? {
  match (self, line) {
    (Native, b"disable-forwarding") if supervised => Some(DisableForwarding)
    (Native, b"recovery") => Some(Recovery)
    (Native, b"trial") if supervised => Some(Trial)
    (Native, b"wired-path") if supervised => Some(WiredPath)
    (_, b"snapshot") => Some(Snapshot(false))
    (Native, b"snapshot-wakes") => Some(Snapshot(false))
    (Direct, b"snapshot-disabled") => Some(Snapshot(true))
    (Direct, b"disable-dhcp" | b"stale-dhcp" | b"enable-dhcp" | b"change-dhcp") =>
      Some(Intent)
    (Dhcp | Native | Fixtures | Direct, b"kill-dhcp") => Some(Interrupt(DHCP))
    (Dns | Native | Fixtures | Direct, b"kill-dns") => Some(Interrupt(DNS))
    (Native, b"pause-dns" | b"brief-dns") => Some(Interrupt(DNS))
    (Native, b"kill-httpd") => Some(Interrupt(HTTPS))
    (Dhcp | Dns | Native, b"kill-ntp") => Some(Interrupt(NTP))
    (Native, b"kill-owner") => Some(Interrupt(NETWORK))
    (Native, b"restart") if supervised => Some(Interrupt(MANAGER))
    (Native, b"reboot") if supervised => Some(Reboot)
    (Native, b"duplicate-owner") => Some(Duplicate)
    (Dhcp | Dns | Native, _) => None
    (_, b"reboot") => Some(Reboot)
    (_, b"restart") => Some(Interrupt(MANAGER))
    (_, b"kill-owner") => Some(Interrupt(NETWORK))
    (_, b"wan-status") => Some(Wan)
    (_, b"dns-status") => Some(DnsStatus)
    (_, b"duplicate-owner") => Some(Duplicate)
    _ => None
  }
}

///|
/// Retry transient observations, never repeat an action.
fn Layout::execute(self : Layout, line : Bytes) -> Bool {
  let cmd = match
    self.profile.command(line, supervised=self.name == "single-lan") {
    None => return false
    Some(DisableForwarding) => {
      guard disable_forwarding() == 0 &&
        @proc.text("/proc/sys/net/ipv4/ip_forward", 32) == Some("0\n") else {
        return false
      }
      println("MC1 forwarding disabled")
      return true
    }
    Some(Trial) => {
      guard @proc.text("/run/active", 16384) is Some(text) &&
        (Some(@json.parse(text, reject_duplicate_keys=true)) catch {
          _ => None
        })
        is Some(active) &&
        active
        is {
          "settings": { "last": String(last), .. },
          "deadline": deadline,
          ..
        } else {
        return false
      }
      let token = match active {
        { "trial_id": String(id), .. } => id
        _ => "-"
      }
      println("MC1 trial \{last} \{deadline.stringify()} \{token}")
      return true
    }
    Some(Recovery) => {
      guard @proc.text("/run/journal/network", 12288) is Some(text) &&
        recovery(text) is Some(events) else {
        return false
      }
      println("MC1 recovery " + events)
      return true
    }
    Some(WiredPath) => {
      println("MC1 path " + wired_path())
      return true
    }
    Some(Reboot) => return signal(1, 2) == 0 // SIGINT
    Some(Intent) => {
      let record = line + b"\n"
      return action(record, record.length()) == 0
    }
    Some(cmd) => cmd
  }
  let end = @proc.now() + (if cmd is Snapshot(_) { 500000L } else { 5000000L })
  let s = for ;; {
    break self.census(cmd is Snapshot(true)) catch {
      Retry if @proc.now() < end => {
        @proc.sleep_us(20000)
        continue
      }
      Retry if cmd is Snapshot(_) => {
        println("MC1 retry")
        return true
      }
      _ => return false
    }
  }
  match cmd {
    Snapshot(_) => self.snapshot(s, wakes=line == b"snapshot-wakes")
    Wan => return wan_status(s.clients)
    DnsStatus => {
      println("init: dns-status")
      println(
        "owner: pids lan-dns=\{s.dnsmasq} radio-dns=0 proxy=\{s.tasks[HTTPS].pid} ap=0 station=0",
      )
    }
    Duplicate =>
      return duplicate_owner(@utf8.encode(self.paths[NETWORK] + "\u0000")) == 0
    Interrupt(role) => return self.interrupt(s, role, line)
    Recovery | DisableForwarding | Trial | WiredPath | Intent | Reboot =>
      return false
  }
  true
}

///|
/// Synchronize with real probes so a short stop cannot pass between checks.
fn wait_dns_check(pid : Int32, condition : String) -> Bool {
  let end = @proc.now() + 15000000L
  while @proc.now() < end {
    if @proc.text("/run/dns/lan.check", 1024) is Some(check) &&
      (Some(@json.parse(check)) catch { _ => None })
      is Some({ "owner": { "pid": actual, .. }, .. }) &&
      actual == @json.to_json(pid) &&
      check.contains("\"\{condition}\"") {
      return true
    }
    @proc.sleep_us(20000)
  }
  false
}

///|
/// Pin the observed task and recheck its start time before signalling.
fn Layout::interrupt(
  self : Layout,
  s : Sample,
  role : Int32,
  line : Bytes,
) -> Bool {
  guard s.tasks.get(role) is Some(t) && t.pid > 1 else { return false }
  let fd = pidfd(t.pid)
  guard fd >= 0 else { return false }
  defer ignore(close(fd))
  guard (same_process(t.pid, t.start) catch { _ => false }) else {
    return false
  }
  let brief = line == b"brief-dns"
  let pause = brief || line == b"pause-dns"
  if pause && !wait_dns_check(t.pid, "Ready") {
    return false
  }
  guard send_signal(
      fd,
      if pause {
        19
      } else if role == MANAGER {
        15
      } else {
        9
      },
    ) ==
    0 else {
    return false
  }
  println("init: \{@utf8.decode_lossy(line)} pid=\{t.pid}")
  if brief {
    let missed = wait_dns_check(t.pid, "TimedOut")
    guard send_signal(fd, 18) == 0 && missed && wait_dns_check(t.pid, "Ready") else {
      return false
    }
    println("MC1 resumed role=dns pid=\{t.pid}")
    return true
  }
  // Exit is insufficient. Require reaping, including the owner's adopted workers.
  let end = @proc.now() + (if pause { 30000000L } else { 4000000L })
  for r, child in s.tasks {
    let retained = (self.profile == Direct && r is (DHCP | DNS)) ||
      self.name == "single-lan"
    if r != role && !(role == NETWORK && r >= DHCP && !retained) {
      continue
    }
    let path = @utf8.encode("/proc/\{child.pid}\u0000")
    for ;; {
      match access(path, 0) {
        2 => break // ENOENT
        0 | 3 | 4 => () // present, ESRCH or EINTR
        errno => {
          println("MC1 proc lookup failed pid=\{child.pid} errno=\{errno}")
          return false
        }
      }
      if @proc.now() >= end {
        println("MC1 reap timeout pid=\{child.pid}")
        return false
      }
      @proc.sleep_us(5000)
    }
  }
  println("MC1 reaped role=\{names[role]} pid=\{t.pid}")
  true
}

///|
fn wan_status(clients : Int32) -> Bool {
  println("init: wan-status")
  guard wan_addresses() == 0 &&
    @proc.text("/proc/net/route", 16384) is Some(routes) else {
    return false
  }
  for row in routes.split("\n") {
    guard row.split("\t").to_array() is ["eth1", "00000000", address, bits, ..] else {
      continue
    }
    let flags = @string.parse_uint(bits, radix=16) catch { _ => return false }
    if (flags & 1) == 0 {
      continue
    }
    let ip = @string.parse_uint(address, radix=16) catch { _ => return false }
    println(
      "owner: wan default via \{ip & 255}.\{ip >> 8 & 255}.\{ip >> 16 & 255}.\{ip >> 24}",
    )
  }
  if @proc.text("/run/wan.servers", 256) is Some(buf) && !buf.is_empty() {
    guard buf.strip_prefix("server=") is Some(rest) &&
      rest.strip_suffix("@eth1\n") is Some(ip) &&
      ipv4(ip.to_owned()) else {
      return false
    }
    println("owner: wan server=\{ip}@eth1")
  }
  println("owner: wan clients=\{clients}")
  true
}

///|
fn boot() -> Layout? {
  guard @proc.start() == 0 && terminal() == 0 else { return None }
  let end = @proc.now() + 15000000
  while access(b"/proc/1/status\x00", 4) != 0 ||
        access(b"/run\x00", 1) != 0 ||
        access(b"/dev/null\x00", 4) != 0 {
    if @proc.now() > end {
      return None
    }
    @proc.sleep_us(10000)
  }
  guard @proc.read("/etc/lepus-layout", 24) is Some(raw) &&
    raw.strip_suffix(b"\n") is Some(name) &&
    profile(name.to_owned(), @env.get_env_var("OPENLEPUS_SERVICES"))
    is Some(plan) else {
    return None
  }
  layout(
    @utf8.decode_lossy(name),
    plan,
    @env.get_env_var("OPENLEPUS_LAN").unwrap_or(""),
    @env.get_env_var("OPENLEPUS_WAN").unwrap_or(""),
  )
}

///|
fn main {
  guard @env.args() is ["/observer"] else { @env.exit(2) }
  guard boot() is Some(plan) else {
    println("MC1 error")
    @env.exit(1)
  }
  println("MC1 ready")
  let buf = FixedArray::make(64, b'\x00')
  for ;; {
    let n = read_command(buf)
    guard n > 0 && buf[n - 1] == b'\n' && !buf[:n].contains(b'\x00') else {
      println("MC1 error")
      @env.exit(1)
    }
    if !plan.execute(Bytes::from_array(buf[:n - 1])) {
      println("MC1 error")
    }
  }
}

///|
/// Report only the wired service timeline. Never forward operation IDs,
/// session identifiers or arbitrary strings from the guest journal.
fn recovery(text : String) -> String? {
  let window = @json.parse(text, reject_duplicate_keys=true) catch {
    _ => return None
  }
  guard window
    is {
      "writer": "Network",
      "entries": Array(rows),
      "stale": false,
      "dropped": 0,
      "failures": 0,
      ..
    } &&
    rows.length() <= 32 else {
    return None
  }
  let events = []
  for row in rows {
    if row is { "subject": ["Service", "LanDhcpDns"], .. } {
      guard row
        is {
          "seq": Number(seq, ..),
          "kind": String(kind),
          "last": String(at),
          ..
        } &&
        kind is ("Missing" | "Repairing" | "Recovered" | "Unknown" | "Failed") else {
        return None
      }
      let last = @string.parse_uint64(at) catch { _ => return None }
      events.push("\{seq.to_int()}:\{kind}:\{last}")
    }
  }
  Some("events=" + events.join(","))
}
