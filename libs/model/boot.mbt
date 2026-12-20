///|
/// Only the two system images can be targets of a one-shot boot record.
#derive(Eq, Debug)
pub(all) enum SystemSlot {
  A
  B
}

///|
pub fn SystemSlot::other(self : SystemSlot) -> SystemSlot {
  match self {
    A => B
    B => A
  }
}

///|
/// Recovery can be the running image, never an update destination.
#derive(Eq, Debug)
pub(all) enum BootSlot {
  System(SystemSlot)
  Recovery
}

///|
pub fn BootSlot::name(self : BootSlot) -> String {
  match self {
    System(A) => "A"
    System(B) => "B"
    Recovery => "R"
  }
}

///|
pub fn BootSlot::parse(name : String) -> BootSlot? {
  match name {
    "A" => Some(System(A))
    "B" => Some(System(B))
    "R" => Some(Recovery)
    _ => None
  }
}

///|
/// The installed boot loaders supply different transport markers. These
/// values describe their arguments; they do not authenticate a boot source.
#derive(Eq, Debug)
pub(all) enum BootTransport {
  UBoot
  Efi
}

///|
/// A direct boot has no firmware markers. EFI slot R is a separate recovery
/// image, never a system trial or an update destination.
#derive(Eq, Debug)
pub(all) enum BootContext {
  Direct
  Installed(BootTransport, SystemSlot, Bool)
  EfiRecovery
}

///|
/// Parse the complete set of loader arguments. Missing, partial or unknown
/// markers are rejected. This alone must not grant service authority.
pub fn BootContext::parse(
  slot : String?,
  medium : String?,
  trial : String?,
) -> BootContext? {
  match (slot, medium, trial) {
    (None, None, None) => Some(Direct)
    (
      Some("A" | "B") as name,
      None
      | Some("uboot") as source,
      Some("0" | "1") as flag,
    ) => {
      let system = if name == Some("A") { A } else { B }
      let transport = if source is None { Efi } else { UBoot }
      Some(Installed(transport, system, flag == Some("1")))
    }
    (Some("R"), None, Some("0")) => Some(EfiRecovery)
    _ => None
  }
}

///|
pub impl @json.ToJson for BootSlot with fn to_json(self) {
  Json::string(self.name())
}

///|
pub impl @json.FromJson for BootSlot with fn from_json(json, path) {
  let name : String = @json.FromJson::from_json(json, path)
  guard BootSlot::parse(name) is Some(slot) else {
    raise path.error("unexpected boot slot")
  }
  slot
}
