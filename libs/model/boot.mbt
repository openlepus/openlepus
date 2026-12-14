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
