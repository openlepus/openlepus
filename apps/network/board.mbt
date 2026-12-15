///|
priv enum RadioInventory {
  SimulatedPair
  Absent
  Unknown
}

///|
/// Only a successful, empty inventory establishes absence. The lab needs
/// two distinct radios. An incomplete pair cannot establish absence.
async fn simulated_radios() -> RadioInventory {
  try {
    if @fs.readdir("/sys/class/ieee80211").is_empty() {
      return Absent
    }
    let ap = @fs.realpath("/sys/class/net/wlan0/phy80211")
    let station = @fs.realpath("/sys/class/net/wlan1/phy80211")
    guard ap != station else { return Unknown }
    println("simulated radios ready")
    SimulatedPair
  } catch {
    err if @async.is_being_cancelled() => raise err
    _ => Unknown
  }
}

///|
async fn discover_ports() -> (String, String) {
  // VirtIO enumeration changes when a dedicated firmware adapter is present.
  // Leave that interface unconfigured in Linux.
  let ports : Map[String, String] = Map([])
  for name in @fs.readdir("/sys/class/net") {
    if name.has_prefix("eth") {
      let mac = @fs.read_text("/sys/class/net/" + name + "/address")
        .trim()
        .to_owned()
      guard !ports.contains(mac) else { fail("ambiguous Ethernet address") }
      ports[mac] = name
    }
  }
  guard ports.get("52:54:00:00:01:01") is Some(wan) &&
    ports.get("52:54:00:00:02:01") is Some(lan) else {
    fail("missing lab Ethernet port")
  }
  (wan, lan)
}

///|
/// Both owners must wait for reset recovery before reading their records.
async fn load_wired() -> @model.Settings {
  let state = if @env.get_env_var("OPENLEPUS_SLOT") is Some(_) {
    "/dev/vda2"
  } else {
    "/dev/vda"
  }
  busy(["mount", "-t", "ext4", state, "/state"])
  // Complete interrupted resets before either controller reads a setting.
  if @env.get_env_var("OPENLEPUS_SLOT") is Some(_) && @fs.exists("/state/reset") {
    wired_store.reset()
    wireless_store.reset()
    busy(["sync"])
    @fs.remove("/state/reset")
    busy(["sync"])
    println("factory reset complete")
  }
  if @router.slot() == Some(Recovery) {
    @model.Settings::initial()
  } else {
    wired_store.read().unwrap_or_else(@model.Settings::initial)
  }
}

///|
/// User storage is independent of the confirmed network settings on vda2.
async fn mount_data() -> Unit {
  guard @env.get_env_var("OPENLEPUS_BOOT") == Some("uboot") else { return }
  try {
    @fs.mkdir("/data", permission=0o700, allow_existing=true)
    busy([
      "mount", "-t", "ext4", "-o", "nodev,nosuid,noexec,noatime", "/dev/vda1", "/data",
    ])
    println("persistent data mounted")
  } catch {
    err if @async.is_being_cancelled() => raise err
    _ => println("persistent data unavailable")
  }
}
