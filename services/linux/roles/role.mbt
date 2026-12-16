///|
#derive(Eq, Debug)
pub(all) enum Role {
  Network
  Manager
  Dhcp
  Dns
}

///|
pub fn Role::argument(self : Role) -> String {
  match self {
    Network => "network"
    Manager => "manager"
    Dhcp => "dhcp"
    Dns => "dns"
  }
}

///|
#derive(Eq, Debug)
pub(all) enum Layout {
  Separate
  Family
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
    (Separate, _) => "/sbin/lepus-" + role.argument()
    (Family, Manager) => "/sbin/lepus-system"
    (Family, Network | Dhcp | Dns) => "/sbin/lepus-net"
  }
  // The manager and controller need the existing root-only inboxes.
  // The two fixtures share neither those privileges nor each other's UID.
  let uid = match role {
    Network | Manager => 0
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
  } else {
    None
  }
}

///|
pub fn Layout::read() -> Layout? {
  let bytes = FixedArray::make(10, b'\x00')
  let n = read_layout(bytes, bytes.length())
  guard n > 0 && n < bytes.length() else { return None }
  parse_layout(Bytes::from_array(bytes[:n]))
}
