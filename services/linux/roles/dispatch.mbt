///|
#derive(Eq, Debug)
pub(all) enum Entry {
  Service(Spec)
  Callback(String)
}

///|
/// A marked udhcpc invocation can only deliver an event. A partial marker
/// cannot fall through to role dispatch. The callback's private pipe is the
/// only destination for lease observations.
fn select_entry(
  allowed : Array[Role],
  args : Array[String],
  get : (String) -> String?,
  read : () -> Layout?,
  provider~ : Bool = false,
) -> (Layout, Entry)? {
  let wired_provider = get("OPENLEPUS_SERVICES") == Some("dhcp")
  guard args is [path, arg, ..] &&
    wired_provider == provider &&
    get("OPENLEPUS_ROLE") == Some("router") &&
    get("OPENLEPUS_SLOT") is None &&
    get("OPENLEPUS_BOOT") is None &&
    get("OPENLEPUS_TRY") is None else {
    return None
  }
  let client = get("OPENLEPUS_WAN_CLIENT_ID")
  let wan = get("OPENLEPUS_WAN_INTERFACE")
  let callback = client is Some(_) || wan is Some(_)
  let role = if callback {
    guard allowed.contains(Network) &&
      client is Some(id) &&
      !id.is_empty() &&
      wan is Some("eth0" | "eth1") &&
      get("interface") == wan &&
      get("OPENLEPUS_WAN") == wan &&
      arg is ("bound" | "renew" | "nak" | "deconfig" | "leasefail") else {
      return None
    }
    Role::Network
  } else {
    guard allowed.iter().find_first(role => role.argument() == arg)
      is Some(role) else {
      return None
    }
    role
  }
  let worker = provider && role == Dhcp
  if worker {
    // The worker decodes the four IPv4 fields and validates the pool.
    guard args is [_, _, "--pid-file=/run/dhcp.pid", dev, _, _, _, _] &&
      get("OPENLEPUS_LAN") == Some(dev) &&
      (dev, get("OPENLEPUS_WAN"))
      is (("eth0", Some("eth1")) | ("eth1", Some("eth0"))) else {
      return None
    }
  } else if args.length() != 2 || (provider && role == Dns) {
    return None
  }
  // Do not even open the manifest for missing, unknown or disallowed roles.
  guard read() is Some(layout) && (!provider || layout == Single) else {
    return None
  }
  let spec = layout.spec(role)
  guard path == spec.executable else { return None }
  if worker {
    // Only the wired provider needs privileged LAN sockets and /run writes.
    return Some((layout, Service({ ..spec, uid: 0, gid: 0, })))
  }
  Some((layout, if callback { Callback(arg) } else { Service(spec) }))
}

///|
/// Check the parent while still privileged. A family executable may also
/// be a callback or a sibling fixture, so compare the entire owner command.
fn parent_matches(
  layout : Layout,
  entry : Entry,
  parent : Int32,
  command : String,
) -> Bool {
  let network = layout.spec(Network)
  match entry {
    Service({ role: Network | Manager, .. }) => parent == 1
    Service({ role: Dhcp | Dns, .. }) if layout.direct_workers() => parent == 1
    Service({ role: Dhcp | Dns, .. }) =>
      parent > 1 &&
      command ==
      network.executable + "\u0000" + network.role.argument() + "\u0000"
    Callback(_) =>
      parent > 1 &&
      command.split("\u0000").to_array()
      is [_, "udhcpc", "-f", "-p", "/run/wan.pid", "-i", dev, "-s", script, ..] &&
      dev is ("eth0" | "eth1") &&
      script == network.executable[:]
  }
}

///|
fn admit(layout : Layout, entry : Entry, provider~ : Bool) -> Bool {
  let parent = parent_pid()
  let network = layout.spec(Network)
  let (executable, launcher) = match entry {
    Callback(_) => (network.executable, "/bin/busybox")
    Service(spec) => {
      let owner = match spec.role {
        Network | Manager => "/init"
        Dhcp | Dns =>
          if layout.direct_workers() {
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
    matches_image(process_id(), c_string(executable)) &&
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
    Callback(_) => parent_pid() == parent
    Service(spec) => {
      if spec.role == Network && layout.direct_workers() && !claim_sender() {
        return false
      }
      let lock = c_string("/run/lepus-" + spec.role.argument() + ".lock")
      guard acquire(lock) >= 0 else { return false }
      // The descriptor is deliberately held until this process exits.
      // It is close-on-exec, including for udhcpc and all child services.
      match spec.role {
        Network | Manager => parent_pid() == 1
        Dhcp if provider => follow_controller(parent)
        Dhcp | Dns => restrict_fixture(spec.uid, spec.gid, parent)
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
/// its foreground DHCP worker. PID 1 still owns the manager and controller.
pub fn enter_provider(allowed : Array[Role]) -> Entry {
  enter_role(allowed, provider=true)
}
