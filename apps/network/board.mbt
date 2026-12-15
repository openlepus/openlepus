///|
priv enum BootMedia {
  Direct
  Efi
  UBoot
}

///|
fn BootMedia::settings(self : BootMedia) -> String {
  match self {
    Direct => "/dev/vda"
    Efi | UBoot => "/dev/vda2"
  }
}

///|
priv enum Radio {
  Absent
  Managed(async (Int32) -> Unit, window~ : Int32)
}

///|
/// The same port mapping and policy govern activation, trials and repairs.
priv struct Wired {
  wan : String
  lan : String
  fixture : LabServices?
}

///|
priv struct LabServices {
  wireless_subnet : @model.IPv4Interface
  dns_records : () -> Array[String]
  radio_rules : (String) -> RadioRules raise
}

///|
fn Wired::wireless_subnet(self : Wired) -> @model.IPv4Interface? {
  self.fixture.map(lab => lab.wireless_subnet)
}

///|
priv struct Board {
  ports : async () -> Wired
  media : BootMedia
  radio : Radio
  wired_window : Int32
  station_probe : (async () -> Unit)?
  store_fault : (async (StoreStep) -> Unit)?
  lab_control : (async (Checkpoint) -> Unit)?
}

///|
/// The direct virt board has exactly two Ethernet ports. The launcher
/// assigns their roles explicitly. Never infer a LAN from a missing WAN.
fn wired_ports(wan : String?, lan : String?) -> Wired raise {
  guard wan is Some(wan) &&
    lan is Some(lan) &&
    (wan, lan) is (("eth0", "eth1") | ("eth1", "eth0")) else {
    fail("expected distinct WAN and LAN on eth0 and eth1")
  }
  { wan, lan, fixture: None, }
}

///|
fn device_board() -> Board {
  {
    ports: () => {
      let ports = wired_ports(
        @env.get_env_var("OPENLEPUS_WAN"),
        @env.get_env_var("OPENLEPUS_LAN"),
      )
      let interfaces = @fs.readdir("/sys/class/net")
      guard interfaces.contains(ports.wan) && interfaces.contains(ports.lan) else {
        fail("missing Ethernet port")
      }
      ports
    },
    media: Direct,
    radio: Absent,
    wired_window: @model.NETWORK_TRIAL_SECONDS,
    station_probe: None,
    store_fault: None,
    lab_control: None,
  }
}

///|
fn lab_media(slot : String?, boot : String?) -> BootMedia {
  if boot == Some("uboot") {
    UBoot
  } else if slot is Some(_) {
    Efi
  } else {
    Direct
  }
}

///|
fn lab_fault() -> (async (StoreStep) -> Unit)? {
  guard verification() else { return None }
  Some(step => {
    let fault = @fs.read_text("/run/store-fault") catch {
      err if @async.is_being_cancelled() => raise err
      _ => return
    }
    let expected : StoreStep = match fault {
      "write" => Write
      "rename" => Rename
      "sync" => Sync
      "restore" => Restore
      _ => return
    }
    if step == expected {
      fail("storage fault in verification guest")
    }
  })
}

///|
fn lab_board() -> Board {
  let station = @env.get_env_var("OPENLEPUS_STATION")
  let (wired_window, wireless_window) = trial_windows(
    station,
    @env.get_env_var("OPENLEPUS_TRIAL"),
  )
  {
    ports: discover_ports,
    media: lab_media(
      @env.get_env_var("OPENLEPUS_SLOT"),
      @env.get_env_var("OPENLEPUS_BOOT"),
    ),
    radio: Managed(run_radio, window=wireless_window),
    store_fault: lab_fault(),
    lab_control: if verification() {
      Some(lab_control)
    } else {
      None
    },
    wired_window,
    station_probe: if station == Some("verify") {
      Some(() => {
        probe_station() catch {
          err if @async.is_being_cancelled() => raise err
          _ => println("station probe failed")
        }
      })
    } else {
      None
    },
  }
}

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
    if @fs.exists("/sys/class/net/wlan1") {
      let peer = @fs.realpath("/sys/class/net/wlan1/phy80211")
      guard ap != peer else { fail("ambiguous radio") }
    } else {
      guard @fs.exists("/run/netns/station") else { return Unknown }
      station(["/bin/busybox", "ip", "link", "show", "dev", "wlan1"]) |> ignore
    }
    println("simulated radios ready")
    SimulatedPair
  } catch {
    err if @async.is_being_cancelled() => raise err
    _ => Unknown
  }
}

///|
async fn discover_ports() -> Wired {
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
  lab_ports(wan, lan)
}

///|
fn lab_ports(wan : String, lan : String) -> Wired {
  {
    wan,
    lan,
    fixture: Some({
      wireless_subnet: lab_wireless,
      dns_records: lab_dns_records,
      radio_rules: lab_radio_rules,
    }),
  }
}

///|
/// A surviving mount belongs to the new owner only if it is the exact
/// filesystem expected by this board. Never stack mounts over unknown data.
fn has_mount(table : String, source : String, target : String) -> Bool raise {
  let mut found = false
  for row in table.split("\n") {
    if row.split(" ").to_array() is [device, path, kind, ..] &&
      path.to_owned() == target {
      guard !found && device.to_owned() == source && kind == "ext4" else {
        fail("unexpected mount")
      }
      found = true
    }
  }
  found
}

///|
/// Both owners must wait for reset recovery before reading their records.
async fn load_wired(media : BootMedia) -> (@model.Settings, Bool) {
  if !has_mount(@fs.read_text("/proc/self/mounts"), media.settings(), "/state") {
    busy(["mount", "-t", "ext4", media.settings(), "/state"])
  }
  // Complete interrupted resets before either controller reads a setting.
  if media is (Efi | UBoot) && @fs.exists("/state/reset") {
    wired_store.reset()
    wireless_store.reset()
    busy(["sync"])
    @fs.remove("/state/reset")
    busy(["sync"])
    println("factory reset complete")
  }
  if @router.slot() == Some(Recovery) {
    (@model.Settings::initial(), false)
  } else {
    let (stored, interrupted) = wired_store.read()
    (stored.unwrap_or_else(@model.Settings::initial), interrupted)
  }
}

///|
/// User storage is independent of the confirmed network settings on vda2.
async fn mount_data(media : BootMedia) -> Unit {
  guard media is UBoot else { return }
  try {
    @fs.mkdir("/data", permission=0o700, allow_existing=true)
    if !has_mount(@fs.read_text("/proc/self/mounts"), "/dev/vda1", "/data") {
      busy([
        "mount", "-t", "ext4", "-o", "nodev,nosuid,noexec,noatime", "/dev/vda1",
        "/data",
      ])
    }
    println("persistent data mounted")
  } catch {
    err if @async.is_being_cancelled() => raise err
    _ => println("persistent data unavailable")
  }
}
