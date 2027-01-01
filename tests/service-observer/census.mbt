///|
let names : ReadOnlyArray[String] = [
  "init", "network", "manager", "dhcp", "dns", "https", "ntp",
]

///|
priv struct Layout {
  name : String
  profile : Profile
  paths : ReadOnlyArray[String]
  lan : String
  wan : String
}

///|
fn layout(name : String, plan : Profile, lan : String, wan : String) -> Layout? {
  if !(plan is (Fixtures | Direct)) &&
    !((lan, wan) is (("eth0", "eth1") | ("eth1", "eth0"))) {
    return None
  }
  let paths = names.map(fn(role) {
    let r = match role {
      "https" => "manager"
      "dhcp" => "dhcpd"
      "dns" => "dnsd"
      "ntp" => "ntpd"
      _ => role
    }
    if r == "init" {
      "/init"
    } else if name.has_prefix("single") {
      "/sbin/lepus"
    } else if name.has_prefix("family") {
      if r == "manager" {
        "/sbin/lepus-system"
      } else {
        "/sbin/lepus-net"
      }
    } else {
      "/sbin/lepus-" + r
    }
  })
  Some({ name, profile: plan, paths, lan, wan, })
}

///|
fn ipv4(value : String) -> Bool {
  guard value.split(".").to_array() is [a, b, c, d] else { return false }
  for part in [a, b, c, d] {
    let n = @string.parse_uint(part, radix=10) catch { _ => return false }
    guard n <= 255 && n.to_string() == part.to_owned() else { return false }
  }
  true
}

///|
/// Match complete argv, not just the inode. WAN callbacks reuse a service executable.
fn Layout::identify(
  self : Layout,
  exe : String,
  args : Array[String],
) -> Int32? {
  guard args is [path, ..] && path == exe else { return None }
  let role = match args {
    [_] => 0
    [_, "network"] => NETWORK
    [_, "manager"] => MANAGER
    [_, "httpd"] if self.name == "single-lan" => HTTPS
    [_, "ntpd"] if self.name == "single-lan" => NTP
    [_, "httpd", "10.42.0.1"] if self.name != "single-lan" => HTTPS
    [_, "ntpd", "--pid-file=/run/ntp.pid", "10.42.0.1", "-"] if self.profile
      is (Dhcp | Dns | Native) &&
      self.name != "single-lan" => NTP
    [_, "dhcpd"] if self.profile is (Fixtures | Direct) ||
      self.name == "single-lan" => DHCP
    [_, "dnsd"] if self.profile is (Fixtures | Direct) ||
      self.name == "single-lan" => DNS
    [_, "dhcpd", "--pid-file=/run/dhcp.pid", lan, ip, mask, first, last] if self.profile
      is (Dhcp | Native) &&
      self.name != "single-lan" &&
      lan == self.lan &&
      [ip, mask, first, last].all(ipv4) => DHCP
    [_, "dnsd", "--pid-file=/run/dns.pid", lan, ip, "board", src, wan] if self.profile
      is (Dns | Native) &&
      self.name != "single-lan" &&
      lan == self.lan &&
      wan == self.wan &&
      ipv4(ip) &&
      (src == "lease" || ipv4(src)) => DNS
    _ => return None
  }
  if self.paths[role] == exe {
    Some(role)
  } else {
    None
  }
}

///|
priv struct Child {
  pid : Int32
  parent : Int32
  start : Int64
  uid : Int32
  nnp : Int64
  ticks : Int64
  progress : Int64
  pss : Int64
  descriptors : Int64
  inode : UInt64
}

///|
priv struct Sample {
  tasks : Map[Int32, Child]
  dnsmasq : Int32
  clients : Int32
  observer : Int64
  provider : Int64
  processes : Int32
  observer_ticks : Int64
  used : Int64
}

///|
/// Never publish a partial census. Retry only processes in transition.
priv suberror Observation {
  Retry
  Invalid
}

///|
fn same_process(pid : Int32, start : Int64) -> Bool raise {
  @proc.stat(pid) is Some(t) && t.start == start
}

///|
fn Layout::inspect(
  self : Layout,
  pid : Int32,
  r : Int32,
  task : @proc.Task,
) -> Child raise {
  guard @proc.inode(@proc.path(pid, "exe")) is Some(actual) &&
    @proc.inode(self.paths[r]) is Some(file) else {
    raise Retry
  }
  guard actual == file else { raise Invalid }
  let fixture = r is (DHCP | DNS) && self.profile is (Fixtures | Direct)
  // The first progress marker comes after the fixture's privilege drop.
  let marker = if fixture {
    guard @proc.text(@proc.path(pid, "comm"), 32) is Some(comm) &&
      comm.strip_prefix(names[r] + "-") is Some(tail) else {
      raise Retry
    }
    guard tail.strip_suffix("\n") is Some(n) &&
      n.iter().all(c => c is ('0'..<='9')) else {
      raise Invalid
    }
    (@string.parse_uint(n, radix=10) catch { _ => raise Invalid }).to_int64()
  } else {
    0L
  }
  guard @proc.text(@proc.path(pid, "status"), 4096) is Some(status) else {
    raise Retry
  }
  let uid = match r {
    DHCP if fixture => 65532
    DNS if fixture => 65533
    HTTPS => 65534
    _ => 0
  }
  let progress = if fixture {
    marker
  } else {
    @proc.field(status, "voluntary_ctxt_switches:")
  }
  // Linux 6.18 reports the number of open descriptors as the size of
  // /proc/PID/fd. Sample before rechecking the process start time.
  let descriptors = @proc.file_size(@proc.path(pid, "fd"))
  let pss = @proc.pss(pid)
  guard actual.1 > 0 &&
    pss > 0 &&
    same_process(pid, task.start) &&
    @proc.field(status, "PPid:") == task.parent.to_int64() else {
    raise Retry
  }
  let nnp = @proc.field(status, "NoNewPrivs:")
  // The HTTPS PID is published just before the worker drops privileges.
  guard @proc.credentials(status, uid) else {
    if r == HTTPS {
      raise Retry
    }
    raise Invalid
  }
  guard nnp == (r != 0).to_int64() && progress >= 0 else { raise Invalid }
  {
    pid,
    parent: task.parent,
    start: task.start,
    ticks: task.ticks,
    uid,
    nnp,
    progress,
    pss,
    descriptors,
    inode: actual.1,
  }
}

///|
fn Layout::census(self : Layout, disabled : Bool) -> Sample raise {
  guard @proc.text("/proc/meminfo", 4096) is Some(mem) else { raise Invalid }
  let total = @proc.field(mem, "MemTotal:")
  let available = @proc.field(mem, "MemAvailable:")
  guard available >= 0 && total >= available else { raise Invalid }
  let tasks : Map[Int32, Child] = Map([])
  let mut provider = 0L
  let mut observer = 0L
  let mut dnsmasq = 0
  let mut clients = 0
  let pids = @proc.pids()
  for pid in pids {
    guard @proc.exe(pid) is Some(exe) else {
      if @proc.stat(pid) is None {
        raise Retry
      }
      continue
    }
    if pid == @proc.self() {
      observer = @proc.pss(pid)
      continue
    }
    if exe == "/usr/sbin/nginx" {
      raise Invalid
    }
    if exe == "/usr/sbin/dnsmasq" {
      let kib = @proc.pss(pid)
      guard dnsmasq == 0 && kib > 0 && @proc.stat(pid) is Some(_) else {
        raise Retry
      }
      provider += kib
      dnsmasq = pid
      continue
    }
    guard @proc.read(@proc.path(pid, "cmdline"), 4096) is Some(raw) &&
      @proc.args(raw) is Some(args) else {
      raise Retry
    }
    if args is [_, _, "-f", "-p", "/run/wan.pid", ..] {
      clients += 1
    }
    guard self.identify(exe, args) is Some(r) else {
      if exe.has_prefix("/sbin/lepus") ||
        exe == "/init" ||
        exe.has_prefix("/usr/sbin/lepus-") {
        raise Retry
      }
      continue
    }
    // A fork may temporarily show its parent's executable and arguments.
    guard @proc.stat(pid) is Some(task) else { raise Retry }
    if (r == 0 && pid != 1) || (r > 0 && r < DHCP && task.parent != 1) {
      raise Retry
    }
    if tasks.contains(r) || (disabled && r == DHCP) {
      raise Invalid
    }
    tasks[r] = self.inspect(pid, r, task)
  }
  guard observer > 0 &&
    tasks.get(HTTPS) is Some(https) &&
    https.pid == @proc.pidfile("/run/https.pid") else {
    raise Retry
  }
  let dhcp = @proc.pidfile("/run/dhcp.pid")
  let dns = @proc.pidfile("/run/dns.pid")
  if self.profile is (Dhcp | Dns | Native) {
    guard tasks.get(NTP) is Some(ntp) &&
      ntp.pid == @proc.pidfile("/run/ntp.pid") else {
      raise Retry
    }
  }
  if self.profile is (Fixtures | Direct) {
    guard dhcp == 0 && dns > 1 && dns == dnsmasq else { raise Retry }
  } else {
    guard dhcp > 1 &&
      dns > 1 &&
      dhcp != dns &&
      (self.profile != Native || dnsmasq == 0) &&
      dhcp == tasks.get(DHCP).map(t => t.pid).unwrap_or(dnsmasq) &&
      dns == tasks.get(DNS).map(t => t.pid).unwrap_or(dnsmasq) else {
      raise Retry
    }
  }
  for r in 0..<names.length() {
    if (r == DHCP && (disabled || self.profile == Dns)) ||
      (r == DNS && self.profile == Dhcp) ||
      (r == NTP && self.profile is (Fixtures | Direct)) {
      continue
    }
    let parent = if r == 0 {
      0
    } else if r < DHCP ||
      self.name == "single-lan" ||
      (r is (DHCP | DNS) && self.profile == Direct) {
      1
    } else {
      tasks[NETWORK].pid
    }
    guard tasks.get(r) is Some(t) &&
      t.parent == parent &&
      same_process(t.pid, t.start) else {
      raise Retry
    }
  }
  guard @proc.stat(@proc.self()) is Some(me) else { raise Retry }
  {
    tasks,
    dnsmasq,
    clients,
    observer,
    observer_ticks: me.ticks,
    processes: pids.length(),
    provider,
    used: total - available,
  }
}

///|
/// Compare only the same live threads at both endpoints. A missing counter
/// makes the sample unavailable, including kernels without scheduler stats.
fn scheduler_fields(pid : Int32) -> String raise {
  let tids = @proc.pids(pid~)
  guard tids.contains(pid) else { raise Retry }
  tids.sort()
  let ids = []
  let mut total = 0L
  for tid in tids {
    guard @proc.stat(tid) is Some(task) &&
      @proc.text(@proc.path(pid, "task/\{tid}/sched"), 8192) is Some(buf) else {
      raise Retry
    }
    let mut count = -1L
    for line in buf.split("\n") {
      if line.split_once(":") is Some((key, value)) &&
        key.trim() == "nr_wakeups" {
        count = @string.parse_int64(value.trim())
        break
      }
    }
    guard count >= 0L && same_process(tid, task.start) else { raise Retry }
    ids.push("\{tid}:\{task.start}")
    total += count
  }
  " threads=" + ids.join(",") + " wakes=\{total}"
}

///|
fn Layout::snapshot(self : Layout, s : Sample, wakes~ : Bool) -> Unit {
  let mut total = 0L
  for r in 0..<names.length() {
    guard s.tasks.get(r) is Some(t) else { continue }
    let extra = if wakes {
      scheduler_fields(t.pid) catch {
        _ => " wakes=unavailable"
      }
    } else {
      ""
    }
    total += t.pss
    println(
      "MC1 role=\{names[r]} exe=\{self.paths[r]} pid=\{t.pid} ppid=\{t.parent} start=\{t.start} inode=\{t.inode} uid=\{t.uid} gid=\{t.uid} nnp=\{t.nnp} progress=\{t.progress} ticks=\{t.ticks} pss=\{t.pss} fds=\{t.descriptors}\{extra}",
    )
  }
  let boot = @proc.text("/proc/sys/kernel/random/boot_id", 64)
    .unwrap_or("")
    .trim()
  println(
    "MC1 snapshot layout=\{self.name} total=\{total} provider=\{s.provider} observer=\{s.observer} used=\{s.used} at=\{@proc.now()/1000} dnsmasq=\{s.dnsmasq} boot=\{boot} processes=\{s.processes} observer_ticks=\{s.observer_ticks}",
  )
}
