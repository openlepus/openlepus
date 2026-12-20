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
fn command(line : StringView, pid : Int32, test_owner : Int32) -> Action? {
  match line {
    "uplink-off"
    | "uplink-next"
    | "uplink-first"
    | "uplink-reject"
    | "renew-lan" if verification_guest() &&
      @env.get_env_var("OPENLEPUS_UPLINK") == Some("verify") &&
      @env.get_env_var("OPENLEPUS_ROLE") ==
      Some(if line == "renew-lan" { "client" } else { "upstream" }) => {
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
  serial : ((StringView, Int32, Int32) -> Action?)?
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
fn device_boot(
  role : String?,
  slot : String?,
  medium : String?,
  trial : String?,
  pair? : (Launch, Launch),
) -> Boot? {
  guard role == Some("router") &&
    @model.BootContext::parse(slot, medium, trial) == Some(Direct) else {
    return None
  }
  let (network, manager) = pair.unwrap_or_else(() => {
    (Launch::single("/network", no_new_privs=true), Launch::single("/router"))
  })
  Some({ program: Router(network), manager, serial: None, })
}

///|
/// Installed system and EFI recovery slots require an explicitly provided
/// role pair. Recovery remains distinct in the shared boot context.
fn installed_boot(
  role : String?,
  slot : String?,
  medium : String?,
  trial : String?,
  pair : (Launch, Launch),
) -> Boot? {
  guard role == Some("router") &&
    @model.BootContext::parse(slot, medium, trial)
    is Some(Installed(_, _, _) | EfiRecovery) else {
    return None
  }
  let (network, manager) = pair
  Some({ program: Router(network), manager, serial: None, })
}

///|
fn supervise(
  boot : Boot,
  workers? : Workers,
  serial_rescue~ : Bool,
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
  let mut owner : Service = Waiting(0L, INITIAL_DELAY_MS)
  let trial = @env.get_env_var("OPENLEPUS_TRY") == Some("1")
  let onboard = @env.get_env_var("OPENLEPUS_SLOT") is Some(_)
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
  let mut service : Service = Waiting(0L, INITIAL_DELAY_MS)
  let mut rescue : Service = if serial_rescue {
    Waiting(0L, INITIAL_DELAY_MS)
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
      owner = owner.reaped(pid, now)
      service = service.reaped(pid, now)
      rescue = rescue.reaped(pid, now)
      if workers is Some(children) {
        (children.reaped)(pid, now)
      }
    }
    let now = monotonic_ms()
    let mut watch : Watch = match workers {
      Some(children) => (children.poll)(now)
      None => { fd: -1, timeout: -1, draining: false, }
    }
    // Reap before restarting. A stopped process is still the sole writer.
    if boot.program is Router(launch) &&
      owner is Waiting(at, _) &&
      now >= at &&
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
        if native_shell {
          Launch::single("/bin/lsh")
        } else {
          Launch::single("/sbin/serial-rescue")
        },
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
        let reboot = action is Reboot
        println(if reboot { "init: reboot" } else { "init: poweroff" })
        sync_filesystems()
        ignore(power(reboot))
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
    let wait = if onboard && (delay < 0 || delay > 1000) { 1000 } else { delay }
    let n = read_input(input, wait, boot.serial is Some(_), watch.fd)
    if onboard && service is (Running(_, _, _) | Waiting(_, _)) {
      let expired = trial &&
        monotonic_ms() >= @model.SYSTEM_TRIAL_SECONDS.to_int64() * 1000L &&
        proc_text(b"/run/confirmed\x00") != "yes"
      if expired || proc_text(b"/run/restarting\x00") == "yes" {
        if expired {
          println("init: unconfirmed trial expired")
        }
        sync_filesystems()
        ignore(power(true))
        halt("trial reboot failed")
      }
    }
    let request = match n {
      -2 => Some(Action::Reboot)
      -15 => Some(Action::Poweroff)
      n if n > 0 && boot.serial is Some(handle) =>
        handle(
          @utf8.decode_lossy(Bytes::from_array(input[:n])).trim(),
          service.pid(),
          owner.pid(),
        )
      _ => None
    }
    if request is Some(action) {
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
fn start(
  boot : Boot?,
  workers? : Workers,
  serial_rescue~ : Bool = false,
  device~ : Bool = false,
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
  } catch {
    err => halt(err.to_string())
  }
  let err = console(device && !serial_rescue)
  if err != 0 {
    halt("console errno=\{err}")
  }
  guard boot is Some(boot) else {
    halt("invalid boot profile")
    return
  }
  let name = b"openlepus-virt"
  if sethostname(name, name.length().to_int64()) != 0 {
    halt("sethostname failed")
  }
  let watchdog = if device { board_watchdog() } else { None }
  println("init: ready pid=1")
  supervise(boot, workers?, serial_rescue~, watchdog?, progress?)
}

///|
/// Start a development guest with the serial console commands.
pub fn run_lab() -> Unit {
  start(Some(lab_boot(@env.get_env_var("OPENLEPUS_ROLE"))))
}

///|
fn wired_boot(pair? : (Launch, Launch)) -> Boot? {
  device_boot(
    @env.get_env_var("OPENLEPUS_ROLE"),
    @env.get_env_var("OPENLEPUS_SLOT"),
    @env.get_env_var("OPENLEPUS_BOOT"),
    @env.get_env_var("OPENLEPUS_TRY"),
    pair?,
  )
}

///|
/// The direct Linux image always starts the wired owner and local manager.
pub fn run_device(pair? : (Launch, Launch), progress? : () -> Int64) -> Unit {
  start(
    wired_boot(pair?),
    device=true,
    progress?,
    serial_rescue=proc_text(b"/etc/securetty\x00") == "ttyS0\n",
  )
}

///|
/// This entry is only for a separately built installed-system image. Its
/// caller must supply the admitted network and manager commands, and the
/// image must independently enforce their roles and board/media identity.
pub fn run_installed(pair : (Launch, Launch)) -> Unit {
  start(
    installed_boot(
      @env.get_env_var("OPENLEPUS_ROLE"),
      @env.get_env_var("OPENLEPUS_SLOT"),
      @env.get_env_var("OPENLEPUS_BOOT"),
      @env.get_env_var("OPENLEPUS_TRY"),
      pair,
    ),
    device=true,
    serial_rescue=proc_text(b"/etc/securetty\x00") == "ttyS0\n",
  )
}

///|
/// Only the experimental PID 1 links the role manifest reader. A missing or
/// invalid manifest must not select a different set of executables.
pub fn run_roles(pair : (Launch, Launch)?, workers? : Workers) -> Unit {
  start(pair.bind(pair => wired_boot(pair~)), workers?)
}
