///|
/// Command names are independent of protocol names, stored leases and
/// the service profiles used by the comparison lab.
pub const HTTPD = "httpd"

///|
pub const DHCPD = "dhcpd"

///|
pub const DNSD = "dnsd"

///|
pub const NTPD = "ntpd"

///|
#derive(Eq, Debug)
pub(all) enum Role {
  Network
  Manager
  Dhcp
  Dns
  Ntp
}

///|
pub fn Role::argument(self : Role) -> String {
  match self {
    Network => "network"
    Manager => "manager"
    Dhcp => DHCPD
    Dns => DNSD
    Ntp => NTPD
  }
}

///|
#derive(Eq, Debug)
pub(all) enum Layout {
  Separate
  Family
  Single
  SeparateInit
  FamilyInit
  SingleInit
  NativeDhcp
  Board
  Installed
}

///|
pub fn Layout::direct_workers(self : Layout) -> Bool {
  self is (SeparateInit | FamilyInit | SingleInit)
}

///|
/// Layout and parsed boot markers must agree before role admission. The
/// layout and markers are not themselves a substitute for ownership checks.
pub fn Layout::accepts_boot(
  self : Layout,
  context : @model.BootContext?,
) -> Bool {
  if self == Installed {
    context is Some(Installed(_, _, _) | EfiRecovery)
  } else {
    context == Some(Direct)
  }
}

///|
/// A missing manifest permits only a direct context for the comparison lab.
/// Device entry points must separately require the expected manifest.
fn boot_context(
  layout : Layout?,
  slot : String?,
  medium : String?,
  trial : String?,
) -> @model.BootContext? {
  let context = @model.BootContext::parse(slot, medium, trial)
  match layout {
    Some(profile) if profile.accepts_boot(context) => context
    None if context == Some(Direct) => context
    _ => None
  }
}

///|
pub fn read_boot_context(
  layout : Layout?,
  get : (String) -> String?,
) -> @model.BootContext? {
  boot_context(
    layout,
    get("OPENLEPUS_SLOT"),
    get("OPENLEPUS_BOOT"),
    get("OPENLEPUS_TRY"),
  )
}

///|
/// The installed virt policy requires both the immutable layout and a
/// consistent firmware context. It does not replace role or parent checks.
pub fn installed_virt() -> Bool {
  let layout = Layout::read()
  layout == Some(Installed) &&
  read_boot_context(layout, @env.get_env_var) is Some(_)
}

///|
/// Each executable uses this same mapping. Only the immutable image selects
/// a layout. A retry preserves this spec and gets a new child PID.
#derive(Eq, Debug)
pub struct Spec {
  layout : Layout
  role : Role
  executable : String
  uid : Int32
  gid : Int32
  no_new_privs : Bool
}

///|
pub fn Layout::spec(self : Layout, role : Role) -> Spec {
  let executable = match (self, role) {
    (Separate | SeparateInit, _) => "/sbin/lepus-" + role.argument()
    (Family | FamilyInit, Manager) => "/sbin/lepus-system"
    (Family | FamilyInit, Network | Dhcp | Dns | Ntp) => "/sbin/lepus-net"
    (Single | SingleInit | NativeDhcp, _) => "/sbin/lepus"
    (Board | Installed, _) => "/sbin/" + role.argument()
  }
  // The manager and controller need the existing root-only inboxes.
  // The two fixtures share neither those privileges nor each other's UID.
  let uid = match role {
    Network | Manager | Ntp => 0
    Dhcp => 65532
    Dns => 65533
  }
  { layout: self, role, executable, uid, gid: uid, no_new_privs: true, }
}

///|
fn parse_layout(content : BytesView) -> Layout? {
  if content == b"separate\n"[:] {
    Some(Separate)
  } else if content == b"family\n"[:] {
    Some(Family)
  } else if content == b"single\n"[:] {
    Some(Single)
  } else if content == b"separate-init\n"[:] {
    Some(SeparateInit)
  } else if content == b"family-init\n"[:] {
    Some(FamilyInit)
  } else if content == b"single-init\n"[:] {
    Some(SingleInit)
  } else if content == b"single-dhcp\n"[:] {
    Some(NativeDhcp)
  } else if content == b"board\n"[:] {
    Some(Board)
  } else if content == b"installed\n"[:] {
    Some(Installed)
  } else {
    None
  }
}

///|
pub fn Layout::read() -> Layout? {
  let bytes = FixedArray::make(15, b'\x00')
  let n = read_layout(bytes, bytes.length())
  guard n > 0 && n < bytes.length() else { return None }
  parse_layout(Bytes::from_array(bytes[:n]))
}
