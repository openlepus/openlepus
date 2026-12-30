///|
fn[T] halt(message : String) -> T {
  // Returning from PID 1 would panic the kernel.
  println("init: fatal \{message}")
  for ;; {
    ignore(pause())
  }
}

///|
fn proc_text(path : Bytes) -> String {
  let buf = FixedArray::make(4096, b'\x00')
  let n = read_proc(path, buf)
  if n > 0 {
    @utf8.decode_lossy(Bytes::from_array(buf[:n]))
  } else {
    ""
  }
}

///|
fn report(pid : Int32) -> Unit {
  let name = proc_text(b"/proc/sys/kernel/hostname\x00").trim()
  let memory = proc_text(b"/proc/meminfo\x00")
  guard memory.after("MemTotal:") is Some(rest) &&
    rest.before("kB") is Some(kb) &&
    !name.is_empty() else {
    println("init: status unavailable")
    return
  }
  println("init: status hostname=\{name} mem_kb=\{kb.trim()} pid=\{pid}")
}

///|
fn verification_guest() -> Bool {
  @env.get_env_var("OPENLEPUS_STATION") == Some("verify") &&
  @env.get_env_var("OPENLEPUS_SLOT") is None
}

///|
/// Publish a complete switch to the disposable verification guest only.
fn lab_switch(path : Bytes, name : StringView) -> Bool {
  let tmp = b"/run/lab-switch.tmp\x00"
  let fd = create_file(tmp, 0o600)
  guard fd >= 0 else { return false }
  defer ignore(@linux.close_fd(fd))
  let bytes = @utf8.encode(name)
  let n = bytes.length().to_int64()
  write_file(fd, bytes, n) == n && rename_file(tmp, path) == 0
}

///|
fn peer_command(
  line : StringView,
  verified : Bool,
  role : String?,
  uplink : Bool,
) -> Bool {
  guard verified else { return false }
  match (line, role) {
    ("renew-lan", Some("client")) => true
    (
      "uplink-off"
      | "uplink-next"
      | "uplink-first"
      | "uplink-reject",
      Some("upstream"),
    ) => uplink
    _ => false
  }
}

///|
fn command(line : StringView, pid : Int32, test_owner : Int32) -> ExitAction? {
  match line {
    "uplink-off"
    | "uplink-next"
    | "uplink-first"
    | "uplink-reject"
    | "renew-lan" if peer_command(
        line,
        verification_guest(),
        @env.get_env_var("OPENLEPUS_ROLE"),
        @env.get_env_var("OPENLEPUS_UPLINK") == Some("verify"),
      ) => {
      if lab_switch(b"/run/peer-action\x00", line) {
        println("init: \{line}")
      }
      None
    }
    "store-write"
    | "store-rename"
    | "store-sync"
    | "store-restore"
    | "store-clear" if test_owner > 1 && verification_guest() => {
      if lab_switch(b"/run/store-fault\x00", line[6:]) {
        println("init: \{line}")
      } else {
        println("init: could not set storage fault")
      }
      None
    }
    "hold-activation"
    | "hold-rollback"
    | "owner-status"
    | "wan-status"
    | "wan-carrier"
    | "pause-lan-dns"
    | "resume-lan-dns"
    | "hide-lan-pid"
    | "restore-lan-pid"
    | "stop-lan-dns"
    | "stop-radio-dns"
    | "dns-status"
    | "stop-lan-dhcp"
    | "stop-radio-dhcp"
    | "dhcp-status"
    | "hold-radio"
    | "clear-radio" if test_owner > 1 && verification_guest() => {
      let path = match line {
        "hold-radio" | "clear-radio" => b"/run/radio-fault\x00"
        _ => b"/run/owner-action\x00"
      }
      if lab_switch(path, line) {
        println("init: \{line}")
      }
      None
    }
    // Pause just the controlled HTTP origin. Its guest kernel can still
    // answer gateway pings. The router and installed images lack this hook.
    "pause-origin" | "resume-origin" if pid > 1 &&
      verification_guest() &&
      @env.get_env_var("OPENLEPUS_ROLE") == Some("upstream") => {
      signal(pid, if line == "pause-origin" { Pause } else { Resume })
      println("init: \{line} pid=\{pid}")
      None
    }
    // Only the isolated verification guest supplies its network child.
    // A suspended owner retains its PID and public records.
    "pause-owner" | "resume-owner" | "stop-owner" | "kill-owner" if test_owner >
      1 &&
      verification_guest() => {
      let sig : @linux.Signal = match line {
        "pause-owner" => Pause
        "resume-owner" => Resume
        "kill-owner" => Kill
        _ => Terminate
      }
      signal(test_owner, sig)
      println("init: \{line} pid=\{test_owner}")
      None
    }
    // Only terminate the child. The normal unexpected-exit path must recover it.
    "restart" => {
      signal(pid, Terminate)
      None
    }
    "reboot" => Some(Reboot)
    "poweroff" => Some(Poweroff)
    "status" => {
      report(pid)
      None
    }
    _ => {
      println("init: commands status restart reboot poweroff")
      None
    }
  }
}

///|
fn signal(pid : Int32, sig : @linux.Signal) -> Unit {
  guard pid > 1 else { return }
  // PID 1 only passes an unreaped child. It cannot be replaced during
  // delivery because this loop is also the sole caller of waitpid.
  try {
    guard @linux.Process::open(pid) is Some(child) else { return }
    defer child.close()
    ignore(child.send(sig))
  } catch {
    err => println("init: signal failed pid=\{pid} \{err}")
  }
}

///|
priv enum Program {
  Demo
  Peer(Launch)
  Router(Launch)
}

///|
priv struct Boot {
  program : Program
  manager : Launch
  serial : ((StringView, Int32, Int32) -> ExitAction?)?
}

///|
fn lab_boot(role : String?, verify~ : Bool = verification_guest()) -> Boot {
  let program : Program = match role {
    Some("probe-server" | "probe-client" | "rescue-client") if verify =>
      Peer(Launch::single("/lab"))
    Some("client" | "upstream" | "lease") => Peer(Launch::single("/lab"))
    Some("router") => Router(Launch::single("/lab", no_new_privs=true))
    _ => Demo
  }
  // The Rescue client owns the lab console while streaming HTTP responses.
  let serial = if verify && role == Some("rescue-client") {
    None
  } else {
    Some(command)
  }
  { program, manager: Launch::single("/router"), serial, }
}

///|
fn native_pair(
  expected : @profile.Layout,
  manifest : @profile.Layout?,
  services : String?,
) -> (Launch, Launch)? {
  guard expected is (Board | Installed) &&
    manifest == Some(expected) &&
    services is None else {
    return None
  }
  fn launch(role : @profile.Role) -> Launch {
    let spec = expected.spec(role)
    {
      executable: spec.executable,
      role: None,
      no_new_privs: spec.no_new_privs,
    }
  }
  Some((launch(Network), launch(Manager)))
}

///|
fn wired_boot(
  pair : (Launch, Launch),
  role : String?,
  context : @model.BootContext?,
) -> Boot? {
  guard role == Some("router") && context is Some(_) else { return None }
  let (network, manager) = pair
  Some({ program: Router(network), manager, serial: None, })
}

///|
fn supervise(
  boot : Boot,
  workers? : Workers,
  serial_rescue~ : Bool,
  native_control~ : Bool,
  watchdog? : Watchdog,
  progress? : () -> Int64,
) -> Unit {
  // The manager can bind before the network owner has even been scheduled.
  // Set up their shared loopback first, independently of LAN and Wi-Fi.
  if boot.program is (Router(_) | Peer(_)) {
    let err = loopback_up()
    if err != 0 {
      // Keep service supervision and the system trial deadline active.
      println("init: loopback failed errno=\{err}")
    }
  }
  let program = match boot.program {
    Peer(launch) => launch
    Router(_) | Demo => boot.manager
  }
  let mut owner = Child::initial(0L)
  let onboard = @env.get_env_var("OPENLEPUS_SLOT") is Some(_)
  let tf = !onboard &&
    boot.program is Router(_) &&
    proc_text(b"/etc/tf-operations\x00") == "board\n" &&
    r3_compatible(proc_text(b"/sys/firmware/devicetree/base/compatible\x00"))
  // The same PID 1 deadline covers factory A/B trials. Legacy TF kits
  // pass an unprefixed digest and retain their original boot behavior.
  let compact = tf &&
    @env.get_env_var("OPENLEPUS_COMPACT_TRIAL") is Some(id) &&
    (id.has_prefix("a-") || id.has_prefix("b-"))
  let trial = compact || @env.get_env_var("OPENLEPUS_TRY") == Some("1")
  let mut trial_pending = trial
  @env.set_env_var("OPENLEPUS_TF_OPERATIONS", if tf { "1" } else { "0" })
  let restart : RestartWindow = { due: None, }
  if onboard || boot.program is Router(_) {
    // One public tag for this boot. Every replacement manager inherits it.
    let session = proc_text(b"/proc/sys/kernel/random/uuid\x00")
      .trim()
      .to_owned()
    @env.set_env_var("OPENLEPUS_BOOT_SESSION", session)
  }
  let native_shell = serial_rescue &&
    proc_text(b"/etc/lepus-native-shell\x00") == "1\n"
  if native_shell && console_context() != 0 {
    println("init: maintenance context unavailable")
  }
  let status : FixedArray[Int32] = [0]
  let input = FixedArray::make(4096, b'\x00')
  let mut service = Child::initial(0L)
  let mut control = if native_control &&
    boot.program is Router(_) &&
    @env.get_env_var("OPENLEPUS_SLOT") != Some("R") {
    SupervisorControl::open(
      @env.get_env_var("OPENLEPUS_BOOT_SESSION").unwrap_or(""),
    )
  } else {
    None
  }
  let mut shutdown : ExitAction? = None
  let mut rescue : Child = if native_shell {
    Child::initial(0L)
  } else {
    Shutdown(Retire)
  }
  let start = match workers {
    Some(children) => children.start
    None => launch => launch.spawn()
  }
  for ;; {
    for ;; {
      let pid = reap(status)
      if pid < 0 {
        halt("waitpid errno=\{-pid}")
      }
      if pid == 0 {
        break
      }
      println("init: reaped pid=\{pid} status=\{exit_status(status[0])}")
      let now = monotonic_ms()
      owner = supervised_reaped(owner, pid, now, shutdown)
      service = supervised_reaped(service, pid, now, shutdown)
      rescue = rescue.reaped(pid, now)
      if workers is Some(children) {
        (children.reaped)(pid, now)
      }
    }
    let now = monotonic_ms()
    if control is Some(endpoint) {
      let (next, next_owner) = endpoint.poll(service, owner, now, allowed=() => {
        restart.due is None &&
        (!trial || proc_text(b"/run/confirmed\x00") == "yes") &&
        proc_text(b"/run/restarting\x00") != "yes"
      })
      if service is Running(pid, _, _) && next is Stopping(_, _, Retire) {
        signal(pid, Terminate)
      }
      if owner is Running(pid, _, _) && next_owner is Stopping(_, _, Retire) {
        signal(pid, Terminate)
      }
      owner = next_owner
      service = next
    }
    let mut watch : Watch = match workers {
      Some(children) => (children.poll)(now)
      None => { fd: -1, timeout: -1, draining: false, }
    }
    // Reap before restarting. A stopped process is still the sole writer.
    if boot.program is Router(launch) &&
      owner.due(now) &&
      !watch.draining &&
      service is (Running(_, _, _) | Waiting(_, _)) {
      owner = owner.start_due(launch, now, owner=true, start~)
      // A successful controller launch just created a fresh inbox. Include
      // it in this wait, even when all other children are already running.
      if workers is Some(children) && owner is Running(_, _, _) {
        watch = (children.poll)(now)
      }
    }
    owner = owner.escalate(now)
    service = service.escalate(now)
    rescue = rescue.escalate(now)
    if service is (Running(_, _, _) | Waiting(_, _)) && rescue is Waiting(_, _) {
      rescue = rescue.start_due(
        Launch::single("/bin/lsh"),
        now,
        owner=false,
        worker="serial rescue",
      )
    }
    match service {
      Shutdown(_) if owner is Stopping(_, _, _) ||
        rescue is Stopping(_, _, _) ||
        watch.draining => ()
      Shutdown(action) => {
        let restart = action is Reboot
        println(if restart { "init: reboot" } else { "init: poweroff" })
        sync_filesystems()
        ignore(reboot(if restart { RB_AUTOBOOT } else { RB_POWER_OFF }))
        halt("power control failed")
      }
      Waiting(_, _) => service = service.start_due(program, now, owner=false)
      _ => ()
    }
    let mut delay = service.next_timeout(
      owner,
      boot.program is Router(_) && !watch.draining,
      monotonic_ms(),
    )
    if watch.draining && service is Shutdown(_) && owner is Shutdown(_) {
      delay = watch.timeout
    } else if watch.timeout >= 0 && (delay < 0 || watch.timeout < delay) {
      delay = watch.timeout
    }
    if rescue is (Waiting(_, _) | Stopping(_, _, _)) {
      let rescue_delay = rescue.timeout(monotonic_ms())
      if delay < 0 || (service is Shutdown(_) && delay == 0) {
        delay = rescue_delay
      } else {
        delay = delay.min(rescue_delay)
      }
    }
    if watchdog is Some(timer) {
      let stamp = match progress {
        Some(observe) => observe()
        None => now
      }
      delay = timer.wait(delay, monotonic_ms(), stamp)
    }
    let active = (onboard || tf) && shutdown is None
    if active {
      delay = restart.wait(delay, monotonic_ms(), trial=trial_pending)
    }
    let control_fd = if control is Some(endpoint) {
      let wait = endpoint.timeout(monotonic_ms())
      if wait >= 0 && (delay < 0 || wait < delay) {
        delay = wait
      }
      endpoint.fd()
    } else {
      -1
    }
    let n = read_input(
      input,
      delay,
      boot.serial is Some(_),
      watch.fd,
      control_fd,
    )
    if active {
      let now = monotonic_ms()
      let at_deadline = trial &&
        now >= @model.SYSTEM_TRIAL_SECONDS.to_int64() * 1000L
      trial_pending = trial && !at_deadline
      let expired = at_deadline && proc_text(b"/run/confirmed\x00") != "yes"
      let requested = !expired &&
        restart.due is None &&
        proc_text(b"/run/restarting\x00") == "yes"
      if restart.ready(now, requested~, expired~) {
        if expired {
          println("init: unconfirmed trial expired")
        }
        sync_filesystems()
        ignore(reboot(RB_AUTOBOOT))
        halt("trial reboot failed")
      }
    }
    let request = match n {
      -2 => Some(ExitAction::Reboot)
      -15 => Some(ExitAction::Poweroff)
      n if n > 0 && boot.serial is Some(handle) =>
        handle(
          @utf8.decode_lossy(Bytes::from_array(input[:n])).trim(),
          service.pid(),
          owner.pid(),
        )
      _ => None
    }
    if request is Some(action) && shutdown is None {
      shutdown = Some(action)
      if control is Some(endpoint) {
        endpoint.close()
        control = None
      }
      let now = monotonic_ms()
      service = service.stop(action, now)
      rescue = rescue.stop(action, now)
      // The opt-in role profile drains both direct children. Their
      // independent retries are disabled before waiting for either PID.
      if boot.manager.role is Some(_) {
        owner = owner.stop(action, now)
      }
      if workers is Some(children) {
        (children.stop)(now)
      }
    }
  }
}

///|
#borrow(source, target, kind, data)
extern "C" fn mount_raw(
  source : Bytes,
  target : Bytes,
  kind : Bytes,
  flags : UInt64,
  data : Bytes?,
) -> Int32 = "mount"

///|
extern "C" fn squash_root() -> Int32 = "openlepus_squash_root"

///|
#borrow(path)
extern "C" fn mkdir(path : Bytes, mode : Int32) -> Int32 = "mkdir"

///|
fn runtime_dirs() -> Int32 {
  match squash_root() {
    0 => return 0
    1 => ()
    err => return -err
  }
  let fs = b"tmpfs\x00"
  let flags = 14UL // MS_NOSUID | MS_NODEV | MS_NOEXEC
  if mount_raw(fs, b"/run\x00", fs, flags, Some(b"mode=0755\x00")) != 0 ||
    mkdir(b"/run/wifi\x00", 0o700) != 0 ||
    mount_raw(fs, b"/tmp\x00", fs, flags, Some(b"mode=1777\x00")) != 0 {
    @linux.last_errno()
  } else {
    0
  }
}

///|
fn Boot::hostname(self : Boot, device~ : Bool) -> Bytes {
  if device && self.program is Router(_) {
    b"openlepus-router"
  } else {
    b"openlepus-virt"
  }
}

///|
fn start(
  boot : Boot?,
  workers? : Workers,
  serial_rescue~ : Bool = false,
  device~ : Bool = false,
  native_control~ : Bool = false,
  progress? : () -> Int64,
) -> Unit {
  guard @linux.process_id() == 1 else {
    println("init: requires PID 1")
    @env.exit(1)
  }
  try {
    @linux.FileSystem::Proc.ensure("/proc", mount_table(initial=true))
    let table = mount_table(initial=false)
    @linux.FileSystem::Devtmpfs.ensure("/dev", table)
    @linux.FileSystem::Sysfs.ensure("/sys", table)
    if @env.get_env_var("OPENLEPUS_SLOT") is Some(_) {
      @linux.FileSystem::SquashFS("/dev/vda4").ensure("/identity", table)
    }
  } catch {
    err => halt(err.to_string())
  }
  let quiet = if boot is Some(b) { b.serial is None } else { true }
  let err = console(if device { !serial_rescue } else { quiet })
  if err != 0 {
    halt("console errno=\{err}")
  }
  let runtime_error = runtime_dirs()
  if runtime_error != 0 {
    halt("runtime directories errno=\{runtime_error}")
  }
  guard boot is Some(boot) else {
    halt("invalid boot profile")
    return
  }
  let name = boot.hostname(device~)
  if sethostname(name, name.length().to_int64()) != 0 {
    halt("sethostname failed")
  }
  let watchdog = if device { board_watchdog() } else { None }
  if device && boot.program is Router(_) {
    println(@serial.banner("Linux  /  ARM64"))
  }
  println("init: ready pid=1")
  supervise(
    boot,
    workers?,
    serial_rescue~,
    native_control~,
    watchdog?,
    progress?,
  )
}

///|
/// Start a development guest with the serial console commands.
pub fn run_lab() -> Unit {
  start(Some(lab_boot(@env.get_env_var("OPENLEPUS_ROLE"))))
}

///|
fn read_boot(layout : @profile.Layout?, pair : (Launch, Launch)) -> Boot? {
  wired_boot(
    pair,
    @env.get_env_var("OPENLEPUS_ROLE"),
    @profile.read_boot_context(layout, @env.get_env_var),
  )
}

///|
fn run_native(layout : @profile.Layout, progress? : () -> Int64) -> Unit {
  guard native_pair(
      layout,
      @profile.Layout::read(),
      @env.get_env_var("OPENLEPUS_SERVICES"),
    )
    is Some(pair) else {
    @env.exit(64)
  }
  @env.set_env_var("OPENLEPUS_SERVICES", "native")
  start(
    read_boot(Some(layout), pair),
    native_control=true,
    device=true,
    progress?,
    serial_rescue=proc_text(b"/etc/securetty\x00") == "ttyS0\n",
  )
}

///|
/// Direct device and emulated watchdog images use the board manifest.
pub fn run_device(progress? : () -> Int64) -> Unit {
  if proc_text(b"/etc/live\x00") == "board\n" {
    @env.set_env_var("OPENLEPUS_ROLE", "router")
    @env.set_env_var("OPENLEPUS_WAN", "wan")
    @env.set_env_var("OPENLEPUS_LAN", "lan0")
    @env.set_env_var("OPENLEPUS_MDNS", "router")
  }
  run_native(Board, progress?)
}

///|
pub fn run_installed() -> Unit {
  run_native(Installed)
}

///|
fn fixture_pair() -> (Launch, Launch) {
  (Launch::single("/network", no_new_privs=true), Launch::single("/router"))
}

///|
/// Only comparison images use standalone programs with no role manifest.
pub fn run_wired_fixture() -> Unit {
  start(
    read_boot(None, fixture_pair()),
    device=true,
    serial_rescue=proc_text(b"/etc/securetty\x00") == "ttyS0\n",
  )
}

///|
/// Synthetic layouts always boot directly, with explicit role arguments.
pub fn run_roles(pair : (Launch, Launch)?, workers? : Workers) -> Unit {
  start(pair.bind(pair => read_boot(None, pair)), workers?)
}
