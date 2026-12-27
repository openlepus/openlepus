///|
/// Panel labels are independent of DSA numbering. The remaining MAC slots
/// are internal links and the optional SFP, never selectable copper jacks.
#derive(Eq)
priv enum Jack {
  Wan
  Lan1
  Lan2
  Lan3
  Lan4
}

///|
priv struct Binding {
  name : String
  slot : Int32
  jack : Jack?
  optional : Bool
}

///|
/// Slots are part of the provisioned identity format, not discovery order.
let hardware : Array[Binding] = [
  { name: "eth0", slot: 0, jack: None, optional: false, },
  { name: "eth1", slot: 1, jack: None, optional: false, },
  { name: "wan", slot: 2, jack: Some(Wan), optional: false, },
  { name: "lan0", slot: 3, jack: Some(Lan1), optional: false, },
  { name: "lan1", slot: 4, jack: Some(Lan2), optional: false, },
  { name: "lan2", slot: 5, jack: Some(Lan3), optional: false, },
  { name: "lan3", slot: 6, jack: Some(Lan4), optional: false, },
  { name: "lan4", slot: 7, jack: None, optional: true, },
]

///|
priv struct Assignment {
  uplink : Jack
  members : Array[Jack]
  gateway : Jack
  bridge : String
}

///|
pub struct Layout {
  wan : String
  bridge : String
  members : Array[String]
  gateway : String
}

///|
fn Jack::device(self : Jack) -> String raise {
  guard hardware.filter(p => p.jack == Some(self)) is [port] else {
    fail("ambiguous panel binding")
  }
  port.name
}

///|
fn Assignment::resolve(self : Assignment) -> Layout raise {
  guard self.bridge.has_prefix("br-") &&
    self.bridge.length() is (4..<=15) &&
    self.bridge.iter().all(c => c is ('a'..<='z' | '0'..<='9' | '-')) &&
    self.members.contains(self.gateway) else {
    fail("invalid LAN bridge or gateway")
  }
  let wan = self.uplink.device()
  let members : Array[String] = []
  for jack in self.members {
    let name = jack.device()
    guard name != wan && !members.contains(name) else {
      fail("conflicting port assignment")
    }
    members.push(name)
  }
  { wan, bridge: self.bridge, members, gateway: self.gateway.device(), }
}

///|
/// Validate the image policy before the controller mutates any interface.
let resolved : Layout? = Some(image.resolve()) catch { _ => None }

///|
pub fn r3_layout() -> Layout raise {
  guard resolved is Some(layout) else { fail("invalid R3 port assignment") }
  { ..layout, members: layout.members.copy(), }
}

///|
/// A missing required device may still be probing. Duplicate identities are
/// a permanent error. Do not compact the slot numbers when SFP is absent.
pub fn r3_inventory(names : Array[String]) -> Array[(Int32, String)]? raise {
  let found : Array[(Int32, String)] = []
  for port in hardware {
    match names.filter(name => name == port.name) {
      [] if port.optional => continue
      [] => return None
      [_] => found.push((port.slot, port.name))
      _ => fail("ambiguous R3 interface")
    }
  }
  Some(found)
}

///|
/// U-Boot and installed images still identify the board by its original
/// physical pair. Only the selected image layout may add a logical pair.
pub fn r3_pair(wan : StringView, lan : StringView) -> Bool {
  (wan == "wan" && lan == "lan0") ||
  (resolved is Some(layout) && wan == layout.wan[:] && lan == layout.bridge[:])
}

///|
pub fn r3_uplink(wan : String?) -> Bool {
  guard wan is Some(name) else { return false }
  name == "wan" || (resolved is Some(layout) && name == layout.wan)
}

///|
pub fn r3_lan(lan : String?) -> Bool {
  lan == Some("lan0") ||
  (resolved is Some(layout) && lan == Some(layout.bridge))
}
