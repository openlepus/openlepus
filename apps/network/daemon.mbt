///|
priv enum Daemon {
  LanDns
  RadioDns
  LanDhcp
  NativeDhcp
  RadioDhcp
  Proxy
  Radio(program~ : String, pid_file~ : String, config_arg~ : String)
}

///|
fn Daemon::pidfile(self : Daemon) -> String {
  match self {
    LanDns => "/run/dns.pid"
    RadioDns => "/run/wlan.pid"
    LanDhcp | NativeDhcp => "/run/dhcp.pid"
    RadioDhcp => "/run/wlan-dhcp.pid"
    Proxy => "/run/nginx.pid"
    Radio(pid_file~, ..) => pid_file
  }
}

///|
/// Only the admitted wired network entry can launch another shared role.
fn shared_workers() -> Bool {
  @env.args() is ["/sbin/lepus", "network"]
}

///|
fn Daemon::program(self : Daemon) -> String {
  match self {
    LanDns | RadioDns | LanDhcp | RadioDhcp => "dnsmasq"
    NativeDhcp => if shared_workers() { "lepus" } else { "lepus-dhcp" }
    Proxy => "nginx"
    Radio(program~, ..) => program
  }
}

///|
fn pid_number(text : StringView) -> Int32? {
  guard !text.is_empty() && text.iter().all(c => c.is_ascii_digit()) else {
    return None
  }
  let n = @string.parse_int(text, radix=10) catch { _ => return None }
  if n > 1 && n.to_string() == text.to_owned() {
    Some(n)
  } else {
    None
  }
}

///|
/// The manager, a WAN callback and the controller can all have the same
/// executable as the worker. Match the role and the fixed PID argument.
fn dhcp_command(exe : String, command : String, shared~ : Bool) -> Bool {
  let args = command.split("\u0000").to_array()
  if shared {
    exe == "/sbin/lepus" &&
    args
    is [
      "/sbin/lepus",
      "dhcp",
      "--pid-file=/run/dhcp.pid",
      "eth0"
      | "eth1",
      _,
      _,
      _,
      _,
      "",
    ]
  } else {
    exe == "/usr/sbin/lepus-dhcp" &&
    args
    is [
      "/usr/sbin/lepus-dhcp",
      "--pid-file=/run/dhcp.pid",
      "eth0"
      | "eth1",
      _,
      _,
      _,
      _,
      "",
    ]
  }
}

///|
/// A stale PID file must never cause the other instance to be stopped.
async fn Daemon::matches(self : Daemon, pid : String) -> Bool {
  let proc = "/proc/" + pid
  guard @fs.read_text(proc + "/comm").trim().to_owned() == self.program() else {
    return false
  }
  let matches = match self {
    NativeDhcp =>
      dhcp_command(
        @fs.realpath(proc + "/exe"),
        @fs.read_text(proc + "/cmdline"),
        shared=shared_workers(),
      )
    LanDns | RadioDns | LanDhcp | RadioDhcp =>
      @fs.read_text(proc + "/cmdline")
      .split("\u0000")
      .any(arg => arg.to_owned() == "--pid-file=" + self.pidfile())
    Proxy =>
      @fs.read_text(proc + "/cmdline").has_prefix("nginx: master process")
    Radio(config_arg~, ..) =>
      @fs.read_text(proc + "/cmdline")
      .split("\u0000")
      .any(arg => arg.to_owned() == config_arg)
  }
  matches && !exited(pid)
}

///|
/// Linux stat encloses comm in parentheses. The name itself can contain
/// spaces and closing parentheses. Only a terminal state releases ownership.
fn exited_stat(stat : String) -> Bool {
  let fields = stat.split(") ").to_array()
  guard fields.length() >= 2 else { return false }
  let tail = fields[fields.length() - 1]
  tail.has_prefix("Z ") || tail.has_prefix("X ")
}

///|
async fn exited(pid : String) -> Bool {
  let proc = "/proc/" + pid
  exited_stat(@fs.read_text(proc + "/stat")) catch {
    err if @async.is_being_cancelled() || @fs.exists(proc) => raise err
    _ => true
  }
}

///|
async fn Daemon::live_match(self : Daemon, entry : String) -> Bool {
  self.matches(entry) catch {
    err if @async.is_being_cancelled() || @fs.exists("/proc/" + entry) =>
      raise err
    _ => false
  }
}

///|
async fn Daemon::pid(self : Daemon) -> Int32? {
  let path = self.pidfile()
  if @fs.exists(path) {
    let record = Some(@fs.read_text(path)) catch {
      err if @async.is_being_cancelled() || @fs.exists(path) => raise err
      _ => None
    }
    if record is Some(text) {
      guard pid_number(text.trim()) is Some(pid) else {
        fail("invalid pid file")
      }
      if self.live_match(pid.to_string()) {
        return Some(pid)
      }
      guard exited(pid.to_string()) else { fail("unexpected process identity") }
    }
  }
  // A daemon can remove its own PID file on exit. Check for a surviving
  // instance before treating a missing file as evidence of a stopped daemon.
  for entry in @fs.readdir("/proc") {
    if pid_number(entry[:]) is Some(_) && self.live_match(entry) {
      fail("live process without matching pid file")
    }
  }
  None
}

///|
async fn Daemon::status(self : Daemon) -> @model.Condition {
  if self.pid() is Some(_) {
    Ready
  } else {
    Drifted
  }
}

///|
/// Recheck the role after pinning the process. Even if Linux recycles its
/// PID during the async reads, the descriptor can only signal the old task.
async fn Daemon::signal(self : Daemon, signal : @linux.Signal) -> Int32? {
  guard self.pid() is Some(pid) && @linux.Process::open(pid) is Some(target) else {
    return None
  }
  defer target.close()
  guard self.pid() is Some(current) else { return None }
  guard current == pid else { fail("daemon changed during signal") }
  if target.send(signal) {
    Some(pid)
  } else {
    None
  }
}

///|
/// A busy dnsmasq can finish a DHCP transaction before handling SIGTERM.
/// Leave time in the wired apply window for address changes and startup.
const STOP_TIMEOUT_MS = 6000

///|
async fn Daemon::stop(self : Daemon) -> Unit {
  guard self.signal(Terminate) is Some(pid) else { return }
  let proc = "/proc/\{pid}"
  // A removed PID file alone does not establish that the sockets are free.
  @async.with_timeout(STOP_TIMEOUT_MS, () => {
    while @fs.exists(proc) && !exited(pid.to_string()) {
      @async.sleep(50)
    }
  })
}

///|
test "process identifiers are canonical positive decimals excluding init" {
  for text in ["", "-1", "1", "+2", "0", "02", "9 10", "9999999999999"] {
    assert_eq(pid_number(text[:]), None)
  }
  assert_eq(pid_number("1234"), Some(1234))
}
