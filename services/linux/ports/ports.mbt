///|
/// The controller verifies the board and its storage before using this
/// mapping. Its children must agree on one complete WAN and LAN pair.
pub fn wired(wan : StringView, lan : StringView, virt~ : Bool = false) -> Bool {
  (wan, lan)
  is (("eth0", "eth1") | ("eth1", "eth0") | ("wan", "lan0" | "br-lan")) ||
  (
    virt &&
    wan is ("eth0" | "eth1" | "eth2") &&
    lan is ("eth0" | "eth1" | "eth2") &&
    wan != lan
  )
}

///|
/// The isolated virt lab discovers port order without a board mapping.
/// A switch port always requires its explicit counterpart.
pub fn accepts_lan(
  dev : StringView,
  wan : String?,
  virt~ : Bool = false,
) -> Bool {
  match wan {
    Some(name) => wired(name, dev, virt~)
    None => dev is ("eth0" | "eth1") || (virt && dev == "eth2")
  }
}

///|
pub fn accepts_wan(
  dev : StringView,
  lan : String?,
  virt~ : Bool = false,
) -> Bool {
  match lan {
    Some(name) => wired(dev, name, virt~)
    None => dev is ("eth0" | "eth1") || (virt && dev == "eth2")
  }
}

///|
/// Validate the resolver's command against the same board mapping on
/// startup and when identifying a process for a later restart.
pub fn dns_worker(
  wan : StringView,
  lan : StringView,
  profile : StringView,
  uplink : String?,
  virt~ : Bool = false,
) -> Bool {
  wired(wan, lan, virt~) &&
  accepts_lan(lan, uplink, virt~) &&
  (uplink is None || (uplink is Some(expected) && expected[:] == wan)) &&
  (profile == "board" || (profile == "lab" && wan != "wan"))
}
