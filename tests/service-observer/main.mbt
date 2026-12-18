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
    (b"single", Some("native")) => Some(Native)
    _ => None
  }
}

///|
// Indices into the fixed native census. ROLES denotes no external worker.
const NETWORK = 1

///|
const MANAGER = 2

///|
const DHCP = 3

///|
const DNS = 4

///|
const ROLES = 5

///|
priv enum Command {
  Snapshot(Bool)
  Interrupt(Int32)
  Intent
  Reboot
  Wan
  DnsStatus
  Duplicate
}

///|
fn Profile::command(self : Profile, line : Bytes) -> Command? {
  match (self, line) {
    (_, b"snapshot") => Some(Snapshot(false))
    (Direct, b"snapshot-disabled") => Some(Snapshot(true))
    (Direct, b"disable-dhcp" | b"stale-dhcp" | b"enable-dhcp" | b"change-dhcp") =>
      Some(Intent)
    (Dhcp | Native | Fixtures | Direct, b"kill-dhcp") => Some(Interrupt(DHCP))
    (Dns | Native | Fixtures | Direct, b"kill-dns") => Some(Interrupt(DNS))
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
/// Retry only transient observations. Never send an action twice.
fn Profile::execute(self : Profile, line : Bytes) -> Bool {
  let cmd = match self.command(line) {
    None => return false
    Some(Reboot) => return signal(1, 2) == 0 // SIGINT
    Some(Intent) => return action(line + b"\x00") == 0
    Some(cmd) => cmd
  }
  let end = boot_us() + (if cmd is Snapshot(_) { 500000L } else { 5000000L })
  while true {
    match census(cmd is Snapshot(true)) {
      1 => break
      0 if boot_us() < end => ignore(usleep(20000))
      0 if cmd is Snapshot(_) => {
        println("MC1 retry")
        return true
      }
      _ => return false
    }
  }
  match cmd {
    Snapshot(_) => {
      snapshot()
      true
    }
    Wan => wan_status() == 0
    DnsStatus => {
      dns_status()
      true
    }
    Duplicate => duplicate_owner() == 0
    Interrupt(role) => interrupt(role, line + b"\x00") == 0
    Intent | Reboot => false
  }
}

///|
fn main {
  guard @env.args() is ["/observer"] else { @env.exit(2) }
  let buf = FixedArray::make(64, b'\x00')
  let n = start(buf, buf.length())
  guard n > 0 &&
    profile(Bytes::from_array(buf[:n]), @env.get_env_var("OPENLEPUS_SERVICES"))
    is Some(plan) else {
    println("MC1 error")
    @env.exit(1)
  }
  let external = match plan {
    Fixtures | Direct => 0
    Dhcp => DNS
    Dns => DHCP
    Native => ROLES
  }
  guard setup(plan == Direct, external) == 0 else {
    println("MC1 error")
    @env.exit(1)
  }
  println("MC1 ready")
  for ;; {
    let n = read_command(buf, buf.length())
    if n < 0 {
      println("MC1 error")
      @env.exit(1)
    }
    if !plan.execute(Bytes::from_array(buf[:n])) {
      println("MC1 error")
    }
  }
}
