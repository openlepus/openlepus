///|
priv enum Daemon {
  LanDns
  RadioDns
  Proxy
  Radio(program~ : String, pid_file~ : String, config_arg~ : String)
}

///|
fn Daemon::pidfile(self : Daemon) -> String {
  match self {
    LanDns => "/run/dns.pid"
    RadioDns => "/run/wlan.pid"
    Proxy => "/run/nginx.pid"
    Radio(pid_file~, ..) => pid_file
  }
}

///|
fn Daemon::program(self : Daemon) -> String {
  match self {
    LanDns | RadioDns => "dnsmasq"
    Proxy => "nginx"
    Radio(program~, ..) => program
  }
}

///|
fn pid_number(text : StringView) -> String? {
  guard !text.is_empty() && text.iter().all(c => c.is_ascii_digit()) else {
    return None
  }
  let n = @string.parse_int(text, radix=10) catch { _ => return None }
  if n > 1 && n.to_string() == text.to_owned() {
    Some(n.to_string())
  } else {
    None
  }
}

///|
/// A stale PID file must never cause the other dnsmasq instance to be stopped.
async fn Daemon::matches(self : Daemon, pid : String) -> Bool {
  let proc = "/proc/" + pid
  guard @fs.read_text(proc + "/comm").trim().to_owned() == self.program() else {
    return false
  }
  match self {
    LanDns | RadioDns =>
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
}

///|
async fn Daemon::pid(self : Daemon) -> String? {
  let path = self.pidfile()
  if @fs.exists(path) {
    guard pid_number(@fs.read_text(path).trim()) is Some(pid) else {
      fail("invalid pid file")
    }
    if @fs.exists("/proc/" + pid) {
      guard self.matches(pid) else { fail("unexpected process identity") }
      return Some(pid)
    }
  }
  // A daemon can remove its own PID file on exit. Check for a surviving
  // instance before treating a missing file as evidence of a stopped daemon.
  for entry in @fs.readdir("/proc") {
    if pid_number(entry[:]) is Some(pid) {
      let found = self.matches(pid) catch {
        err if @fs.exists("/proc/" + pid) => raise err
        _ => false
      }
      if found {
        fail("live process without matching pid file")
      }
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
/// A busy dnsmasq can finish a DHCP transaction before handling SIGTERM.
/// Leave time in the wired apply window for address changes and startup.
const STOP_TIMEOUT_MS = 6000

///|
async fn Daemon::stop(self : Daemon) -> Unit {
  guard self.pid() is Some(pid) else { return }
  let proc = "/proc/" + pid
  busy(["kill", pid]) catch {
    err if @async.is_being_cancelled() || @fs.exists(proc) => raise err
    _ => return
  }
  // A removed PID file alone does not establish that the sockets are free.
  @async.with_timeout(STOP_TIMEOUT_MS, () => {
    while @fs.exists(proc) {
      @async.sleep(50)
    }
  })
}

///|
test "process identifiers are canonical positive decimals excluding init" {
  for text in ["", "-1", "1", "+2", "0", "02", "9 10", "9999999999999"] {
    assert_eq(pid_number(text[:]), None)
  }
  assert_eq(pid_number("1234"), Some("1234"))
}
