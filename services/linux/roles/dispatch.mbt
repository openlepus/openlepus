///|
#derive(Eq, Debug)
pub(all) enum Entry {
  Service(Spec)
}

///|
/// Accept canonical dotted decimals in the command. The worker checks
/// whether the given endpoints are usable before opening its listener.
fn ipv4_argument(text : String) -> Bool {
  guard text.length() <= 15 else { return false }
  let parts = text.split(".").to_array()
  guard parts.length() == 4 else { return false }
  for part in parts {
    let value = @string.parse_uint(part, radix=10) catch { _ => return false }
    guard value <= 255U && value.to_string() == part.to_owned() else {
      return false
    }
  }
  true
}

///|
/// Only the wired board shares an executable. Lab records and the radio
/// worker belong to the standalone test image.
fn wired_worker(
  role : Role,
  profile : String?,
  args : Array[String],
  get : (String) -> String?,
  virt~ : Bool = false,
) -> Bool {
  guard get("OPENLEPUS_LAN") is Some(lan) &&
    get("OPENLEPUS_WAN") is Some(wan) &&
    @ports.wired(wan, lan, virt~) else {
    return false
  }
  match (role, profile, args) {
    (
      Dhcp,
      Some("dhcp" | "native"),
      [_, _, "--pid-file=/run/dhcp.pid", dev, address, mask, first, last],
    ) => dev == lan && [address, mask, first, last].all(ipv4_argument)
    (
      Dns,
      Some("dns" | "native"),
      [_, _, "--pid-file=/run/dns.pid", dev, address, "board", source, uplink],
    ) =>
      dev == lan &&
      uplink == wan &&
      ipv4_argument(address) &&
      (source == "lease" || ipv4_argument(source))
    (Ntp, _, [_, _, "--pid-file=/run/ntp.pid", address, serve]) =>
      ipv4_argument(address) && serve == "-"
    _ => false
  }
}

///|
/// Either retired WAN callback marker precludes command and service dispatch,
/// even when its value is empty. Native DHCP stays inside the controller.
pub fn has_wan_callback(get : (String) -> String?) -> Bool {
  get("OPENLEPUS_WAN_CLIENT_ID") is Some(_) ||
  get("OPENLEPUS_WAN_INTERFACE") is Some(_)
}

///|
fn native_wiring(get : (String) -> String?) -> Bool {
  get("OPENLEPUS_SERVICES") == Some("native") &&
  get("OPENLEPUS_LAN") == Some("eth0") &&
  get("OPENLEPUS_WAN") == Some("eth1")
}

///|
fn select_entry(
  allowed : Array[Role],
  raw : Array[String],
  get : (String) -> String?,
  read : () -> Layout?,
  provider~ : Bool = false,
) -> (Layout, Entry)? {
  guard !has_wan_callback(get) else { return None }
  // This only normalizes a candidate selector. The trusted layout, actual
  // executable identity, parent and privileges are checked independently.
  let args = if raw is [path, .. rest] {
    match
      allowed.iter().find_first(role => Board.spec(role).executable == path) {
      Some(role) => [path, role.argument(), ..rest]
      None => raw
    }
  } else {
    raw
  }
  let profile = get("OPENLEPUS_SERVICES")
  let wired_provider = profile is Some("dhcp" | "dns" | "native")
  guard args is [path, arg, ..] &&
    wired_provider == provider &&
    get("OPENLEPUS_ROLE") == Some("router") else {
    return None
  }
  guard allowed.iter().find_first(role => role.argument() == arg) is Some(role) else {
    return None
  }
  let worker = provider && role is (Dhcp | Dns | Ntp)
  if !worker && args.length() != 2 {
    return None
  }
  // Do not even open the manifest for missing, unknown or disallowed roles.
  guard read() is Some(layout) &&
    (if provider {
      match layout {
        Single => true // Comparison fixture with selectable workers.
        NativeLan => native_wiring(get)
        Board | Installed => profile == Some("native")
        _ => false
      }
    } else {
      !(layout is (NativeLan | Board | Installed))
    }) else {
    return None
  }
  guard read_boot_context(Some(layout), get) is Some(_) else { return None }
  if layout == NativeLan && role is (Dhcp | Dns | Ntp) {
    guard args.length() == 2 else { return None }
  } else if worker {
    guard wired_worker(role, profile, args, get, virt=layout == Installed) else {
      return None
    }
  }
  let spec = layout.spec(role)
  guard path == spec.executable else { return None }
  if worker {
    // Only the wired provider needs privileged LAN sockets and /run writes.
    return Some((layout, Service({ ..spec, uid: 0, gid: 0, })))
  }
  Some((layout, Service(spec)))
}

///|
/// Check the parent while still privileged. A family executable may also
/// be a sibling fixture, so compare the entire owner command.
fn parent_matches(
  layout : Layout,
  entry : Entry,
  parent : Int32,
  command : String,
) -> Bool {
  let network = layout.spec(Network)
  match entry {
    Service({ role: Network | Manager, .. }) => parent == 1
    Service({ role: Dhcp | Dns | Ntp, .. }) if layout == NativeLan =>
      parent == 1
    Service({ role: Dhcp | Dns | Ntp, .. }) if layout.direct_workers() =>
      parent == 1
    Service({ role: Dhcp | Dns | Ntp, .. }) =>
      parent > 1 &&
      command ==
      network.executable +
      (if layout is (Board | Installed) {
        "\u0000"
      } else {
        "\u0000" + network.role.argument() + "\u0000"
      })
  }
}

///|
fn admit(layout : Layout, entry : Entry, provider~ : Bool) -> Bool {
  let parent = parent_pid()
  let network = layout.spec(Network)
  let (executable, launcher) = match entry {
    Service(spec) => {
      let owner = match spec.role {
        Network | Manager => "/init"
        Dhcp | Dns | Ntp =>
          if layout.direct_workers() ||
            (layout == NativeLan && spec.role is (Dhcp | Dns | Ntp)) {
            "/init"
          } else {
            network.executable
          }
      }
      (spec.executable, owner)
    }
  }
  guard parent >= 1 &&
    restricted_root() &&
    matches_image(1, b"/init\x00") &&
    matches_image(@linux.process_id(), c_string(executable)) &&
    matches_image(parent, c_string(launcher)) else {
    return false
  }
  let command = if parent == 1 {
    ""
  } else {
    let buf = FixedArray::make(1024, b'\x00')
    let n = read_command(parent, buf, buf.length())
    guard n > 0 && n < buf.length() else { return false }
    @utf8.decode_lossy(Bytes::from_array(buf[:n]))
  }
  guard parent_matches(layout, entry, parent, command) else { return false }
  match entry {
    Service(spec) => {
      if spec.role == Network && layout.direct_workers() && !claim_sender() {
        return false
      }
      if layout == NativeLan && spec.role is (Network | Dhcp | Dns | Ntp) {
        guard claim_sender() else { return false }
        lan_channel.val = publisher.val
      }
      let lock = c_string("/run/lepus-" + spec.role.argument() + ".lock")
      guard acquire(lock) >= 0 else { return false }
      // The descriptor is deliberately held until this process exits.
      // It is close-on-exec, including for all child services.
      match spec.role {
        Network | Manager => parent_pid() == 1
        Dhcp | Dns | Ntp if layout == NativeLan =>
          parent == 1 && follow_parent(parent)
        Dhcp | Dns | Ntp if provider => follow_controller(parent)
        Dhcp | Dns => restrict_worker(spec.uid, spec.gid, parent)
        Ntp => false
      }
    }
  }
}

///|
/// Each experimental entry point supplies a fixed allowlist. Refuse invalid
/// invocations before starting any service, opening a socket or claiming an
/// inbox. Never log raw arguments or callback data.
fn enter_role(allowed : Array[Role], provider~ : Bool) -> Entry {
  guard select_entry(
      allowed,
      @env.args(),
      @env.get_env_var,
      Layout::read,
      provider~,
    )
    is Some((layout, entry)) &&
    admit(layout, entry, provider~) else {
    @env.exit(64)
  }
  entry
}

///|
/// Enter a fixture layout. Its workers always drop privileges.
pub fn enter(allowed : Array[Role]) -> Entry {
  enter_role(allowed, provider=false)
}

///|
/// Enter the wired provider image. Only the network controller may start
/// its foreground workers. PID 1 still owns the manager and controller.
pub fn enter_provider(allowed : Array[Role]) -> Entry {
  enter_role(allowed, provider=true)
}

///|
/// A generated service adapter accepts only its own fully admitted role.
pub fn enter_named(expected : Role) -> Unit {
  match enter_provider([expected]) {
    Service(spec) if spec.role == expected => ()
    _ => @env.exit(64)
  }
}
