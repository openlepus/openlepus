///|
/// The controller verifies the board and its storage before using this
/// mapping. Its children must agree on one complete WAN and LAN pair.
pub fn wired(wan : StringView, lan : StringView) -> Bool {
  (wan, lan) is (("eth0", "eth1") | ("eth1", "eth0") | ("wan", "lan0"))
}

///|
/// The isolated virt lab discovers port order without a board mapping.
/// A switch port always requires its explicit counterpart.
pub fn accepts_lan(dev : StringView, wan : String?) -> Bool {
  match wan {
    Some(name) => wired(name, dev)
    None => dev is ("eth0" | "eth1")
  }
}

///|
pub fn accepts_wan(dev : StringView, lan : String?) -> Bool {
  match lan {
    Some(name) => wired(dev, name)
    None => dev is ("eth0" | "eth1")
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
) -> Bool {
  wired(wan, lan) &&
  accepts_lan(lan, uplink) &&
  (profile == "board" || (profile == "lab" && lan != "lan0"))
}
