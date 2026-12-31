///|
priv enum Daemon {
  LanDns
  RadioDns
  Dnsd(@service.Subnet)
  LanDhcp
  Dhcpd(@service.Subnet)
  RadioDhcp
  Httpd
  Ntpd
  Radio(program~ : String, pid_file~ : String, config_arg~ : String)
}

///|
fn Daemon::pidfile(self : Daemon) -> String {
  match self {
    LanDns | Dnsd(Lan) => @roles.dns_pidfile(Lan)
    RadioDns | Dnsd(Radio) => @roles.dns_pidfile(Radio)
    LanDhcp | Dhcpd(Lan) => "/run/dhcp.pid"
    RadioDhcp | Dhcpd(Radio) => "/run/wlan-dhcp.pid"
    Httpd => "/run/https.pid"
    Ntpd => "/run/ntp.pid"
    Radio(pid_file~, ..) => pid_file
  }
}

///|
/// Only the admitted wired network entry can launch another shared role.
fn shared_workers() -> Bool {
  @env.args() is (["/sbin/lepus", "network"] | ["/sbin/network"])
}

///|
fn board_workers() -> Bool {
  @env.args() is ["/sbin/network"]
}

///|
fn Daemon::program(self : Daemon) -> String raise {
  match self {
    LanDns | RadioDns | LanDhcp | RadioDhcp => "dnsmasq"
    Dhcpd(_) | Dnsd(_) | Ntpd =>
      if board_workers() {
        self.native_role()
      } else if shared_workers() {
        "lepus"
      } else {
        "lepus-" + self.native_role()
      }
    Httpd => @roles.httpd_executable().rev_split_once("/").unwrap().1.to_owned()
    Radio(program~, ..) => program
  }
}

///|
/// The caller sets the launch deadline. Only a confirmed child may outlive
/// this handshake. DNS keeps both pipes for its resolver control channel.
async fn Daemon::start_foreground(
  self : Daemon,
  group : @async.TaskGroup,
  path : String,
  args : Array[String],
  extra_env? : Map[String, String],
  resolvers? : @router.Resolvers,
) -> @process.Process {
  let (ready, channel) = match self {
    Httpd => (b"https ready\n", false)
    Dhcpd(_) => (b"1", false)
    Ntpd => (b"1", false)
    Dnsd(_) => (b"1", true)
    _ => fail("expected a foreground daemon")
  }
  let child = @process.spawn(
    group,
    path,
    args,
    extra_env?,
    stdin=if channel { FeedFromParent } else { Empty },
    stdout=Collect,
    no_wait=true,
    cancel_handler=@process.hard_cancel(),
  )
  errdefer @async.protect_from_cancel(() => {
    if channel {
      child.stdin.close()
    }
    defer child.stdout.close()
    child.cancel()
    ignore(child.wait())
  })
  let expected = if resolvers is Some(pair) {
    let frame = pair.encode(1UL)
    child.stdin.write(frame)
    frame
  } else {
    ready
  }
  guard child.stdout.read_exactly(expected.length()) == expected &&
    self.pid() == Some(child.pid) else {
    fail("foreground daemon unavailable")
  }
  if !channel {
    child.stdout.close()
  }
  child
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
fn Daemon::native_role(self : Daemon) -> String {
  match self {
    Dhcpd(_) => @roles.DHCPD
    Dnsd(_) => @roles.DNSD
    Httpd => @roles.HTTPD
    Ntpd => @roles.NTPD
    _ => ""
  }
}

///|
/// Keep the entry used to launch a foreground worker identical to the one
/// checked on readback. The shared executable needs an explicit role.
fn Daemon::entry(self : Daemon, shared~ : Bool) -> (String, Array[String]) {
  let role = self.native_role()
  if shared && board_workers() {
    ("/sbin/" + role, [])
  } else if shared {
    ("/sbin/lepus", [role])
  } else {
    ("/usr/sbin/lepus-" + role, [])
  }
}

///|
/// The manager and controller can share the same executable as a worker.
/// Match the complete command shape including its terminator.
fn Daemon::native_command(
  self : Daemon,
  exe : String,
  command : String,
  shared~ : Bool,
  uplink~ : String? = @env.get_env_var("OPENLEPUS_WAN"),
) -> Bool {
  let (path, prefix) = self.entry(shared~)
  let args = command.split("\u0000").to_array()
  guard exe == path &&
    args.length() == 8 + prefix.length() &&
    args[0] == path[:] &&
    (prefix.is_empty() || args[1] == prefix[0][:]) else {
    return false
  }
  let rest = args[1 + prefix.length():]
  match (self, rest) {
    (Dhcpd(Lan), ["--pid-file=/run/dhcp.pid", dev, _, _, _, _, ""]) =>
      @ports.accepts_lan(dev, uplink, virt=@roles.installed_virt())
    (
      Dhcpd(Radio),
      [
        "--pid-file=/run/wlan-dhcp.pid",
        "wlan0",
        "10.43.0.1",
        "255.255.255.0",
        "10.43.0.20",
        "10.43.0.80",
        "",
      ],
    ) => !@ports.r3_uplink(uplink)
    (Dnsd(subnet), [.. args, ""]) => {
      let fields = args.map(field => field.to_owned())
      @roles.DnsPlan::parse(fields[:], uplink, virt=@roles.installed_virt())
      is Some(plan) &&
      plan.subnet == subnet
    }
    _ => false
  }
}

///|
/// A stale PID file must never cause the other instance to be stopped.
async fn Daemon::matches(self : Daemon, pid : String) -> Bool {
  let proc = "/proc/" + pid
  guard @fs.read_text(proc + "/comm").trim().to_owned() == self.program() else {
    return false
  }
  if self is (Dhcpd(Lan) | Dnsd(Lan) | Httpd | Ntpd) &&
    @roles.supervised_lan() is Some(_) {
    return @fs.realpath(proc + "/exe") == "/sbin/lepus" &&
      @fs.read_text(proc + "/cmdline") ==
      "/sbin/lepus\u0000" + self.native_role() + "\u0000" &&
      live_direct_child(@fs.read_text(proc + "/stat"))
  }
  let matches = match self {
    Dhcpd(_) | Dnsd(_) =>
      self.native_command(
        @fs.realpath(proc + "/exe"),
        @fs.read_text(proc + "/cmdline"),
        shared=shared_workers(),
      )
    Ntpd =>
      ntp_command(
        self.entry(shared=shared_workers()).0,
        @fs.realpath(proc + "/exe"),
        @fs.read_text(proc + "/cmdline"),
        shared=shared_workers() && !board_workers(),
      )
    LanDns | RadioDns | LanDhcp | RadioDhcp =>
      @fs.read_text(proc + "/cmdline")
      .split("\u0000")
      .any(arg => arg.to_owned() == "--pid-file=" + self.pidfile())
    Httpd =>
      httpd_command(
        @roles.httpd_executable(),
        @fs.realpath(proc + "/exe"),
        @fs.read_text(proc + "/cmdline"),
      )
    Radio(config_arg~, ..) =>
      @fs.read_text(proc + "/cmdline")
      .split("\u0000")
      .any(arg => arg.to_owned() == config_arg)
  }
  matches && !exited(pid)
}

///|
/// The manager can have the same executable and process name.
fn httpd_command(expected : String, exe : String, command : String) -> Bool {
  guard exe == expected else { return false }
  match command.split("\u0000").to_array() {
    [path, address, ""] if expected == "/sbin/httpd" =>
      path == expected[:] && !address.is_empty()
    [path, role, address, ""] if expected != "/sbin/httpd" =>
      role == @roles.HTTPD[:] && path == expected[:] && !address.is_empty()
    _ => false
  }
}

///|
/// The clock owner shares the service executable. Its command carries the
/// active LAN address and an explicit serve flag, never a wildcard.
fn ntp_command(
  expected : String,
  exe : String,
  command : String,
  shared~ : Bool,
) -> Bool {
  let args = command.split("\u0000").to_array()
  guard args.length() == (if shared { 6 } else { 5 }) else { return false }
  let worker_args = if shared { args[2:] } else { args[1:] }
  exe == expected &&
  args[0] == expected[:] &&
  (!shared || args[1] == @roles.NTPD[:]) &&
  worker_args is [pidfile, address, serve, ""] &&
  pidfile == "--pid-file=/run/ntp.pid" &&
  !address.is_empty() &&
  serve == "-"
}

///|
/// Linux comm can contain spaces and closing parentheses. The state and
/// parent follow the last delimiter. A stopped child still has an owner.
fn worker_state(stat : String) -> (Bool, StringView)? {
  guard stat.rev_split_once(") ") is Some((_, tail)) &&
    tail.split_once(" ") is Some((state, rest)) &&
    state.length() == 1 else {
    return None
  }
  Some((state == "Z" || state == "X", rest))
}

///|
/// Read the parent and terminal state from the same final observation.
fn live_direct_child(stat : String) -> Bool {
  worker_state(stat) is Some((false, fields)) && fields.has_prefix("1 ")
}

///|
fn exited_stat(stat : String) -> Bool {
  worker_state(stat) is Some((true, _))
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
