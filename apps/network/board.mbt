///|
priv enum BootMedia {
  Direct
  BpiR3Sd
  Efi
  UBoot
}

///|
fn BootMedia::settings(self : BootMedia) -> String {
  match self {
    Direct => "/dev/vda"
    BpiR3Sd => @linux.R3_STATE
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
  services : Listeners
  https : ForegroundSlot
  ntp : ForegroundSlot
  mut time_sources : Array[String]
  mut time_revision : UInt64
}

///|
priv struct LabServices {
  wireless_subnet : @model.IPv4Interface?
  dns_records : () -> Array[String]
  radio_rules : (String) -> RadioRules
}

///|
fn Wired::wireless_subnet(self : Wired) -> @model.IPv4Interface? {
  self.fixture.bind(lab => lab.wireless_subnet)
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
/// Never infer a LAN from a missing WAN, even when its link is down.
fn wired_ports(
  wan : String?,
  lan : String?,
  profile~ : String? = None,
  virt~ : Bool = false,
) -> Wired raise {
  guard wan is Some(wan) && lan is Some(lan) && @ports.wired(wan, lan, virt~) else {
    fail("expected a supported WAN and LAN pair")
  }
  {
    wan,
    lan,
    fixture: None,
    https: ForegroundSlot::new(),
    ntp: ForegroundSlot::new(),
    time_sources: [],
    time_revision: 0UL,
    services: Listeners::new(Lan, option=profile),
  }
}

///|
/// PHY link messages can interrupt the UART in the middle of the TLS
/// fingerprint. Keep notices and higher priorities on the console, leave
/// quieter settings alone and retain the full kernel log for diagnostics.
async fn limit_tf_console(path : String) -> Unit {
  let fields = @fs.read_text(path).trim().split("\t")
  guard fields.next() is Some(first) else { return }
  if @string.parse_int(first, radix=10) > 6 {
    @fs.write_text(path, "6\n")
  }
}

///|
/// MMC and DSA can both finish probing after /init. Wait for enumeration,
/// never for carrier. A disconnected WAN must allow local management.
async fn prepare_bpi_r3() -> Unit {
  let tree = "/sys/firmware/devicetree/base"
  guard @fs.read_text(tree + "/compatible").has_prefix("bananapi,bpi-r3\u0000") &&
    @fs.exists(tree + "/soc/mmc@11230000/cap-sd-highspeed") else {
    fail("BPI-R3 microSD device tree required")
  }
  let layout = @ports.r3_layout()
  let live = @fs.exists("/etc/live")
  let state = BootMedia::BpiR3Sd.settings()
  let event = @linux.R3_STATE_SYS + "/uevent"
  let inventory = @async.with_timeout(10000, () => {
    for ;; {
      if (live || (@fs.exists(state) && @fs.exists(event))) &&
        @ports.r3_inventory(@fs.readdir("/sys/class/net")) is Some(found) {
        break found
      }
      @async.sleep(50)
    }
  })
  guard live ||
    (
      @fs.kind(state, follow_symlink=false) is BlockDevice &&
      @fs.read_text(@linux.R3_MEDIA_TYPE).trim() == "SD" &&
      @linux.r3_state_partition(@fs.read_text(event))
    ) else {
    fail("BPI-R3 state partition required")
  }
  if live || @fs.exists("/etc/tf-local") {
    @netlink.check_bridge(layout)
    limit_tf_console("/proc/sys/kernel/printk")
    let volume : @linux.FileSystem = if live {
      LiveState
    } else {
      Ext4(state, restricted=false)
    }
    volume.ensure("/state", @fs.read_text("/proc/self/mounts"))
    if live && !@fs.exists("/run/device") && !@fs.exists("/state/identity") {
      @identity.seed_live("/state")
    }
    let identity = @identity.load_local(
      "/state",
      mdns=@env.get_env_var("OPENLEPUS_MDNS") == Some("router"),
    )
    for (i, name) in inventory {
      @netlink.ensure_local_mac(name, identity.addresses[i])
    }
    identity.publish("/run")
    println(
      "Wired device \{identity.id} certificate SHA256 \{identity.fingerprint}",
    )
  }
  @netlink.prepare_bridge(layout)
  @env.set_env_var("OPENLEPUS_WAN", layout.wan)
  @env.set_env_var("OPENLEPUS_LAN", layout.bridge)
  println(
    if live {
      "BPI-R3 Live RAM state and switch ports ready"
    } else {
      "BPI-R3 microSD state and switch ports ready"
    },
  )
}

///|
fn device_board(
  wan~ : String? = @env.get_env_var("OPENLEPUS_WAN"),
  lan~ : String? = @env.get_env_var("OPENLEPUS_LAN"),
) -> Board {
  let r3 = wan is Some(w) && lan is Some(l) && @ports.r3_pair(w, l)
  Board::wired(if r3 { BpiR3Sd } else { Direct }, () => {
    let (uplink, downstream) = if r3 {
      let layout = @ports.r3_layout()
      (Some(layout.wan), Some(layout.bridge))
    } else {
      (wan, lan)
    }
    let ports = wired_ports(
      uplink,
      downstream,
      profile=@router.prepare_lan_services(),
    )
    let interfaces = @fs.readdir("/sys/class/net")
    guard interfaces.contains(ports.wan) && interfaces.contains(ports.lan) else {
      fail("missing Ethernet port")
    }
    ports
  })
}

///|
fn Board::wired(media : BootMedia, ports : async () -> Wired) -> Board {
  {
    ports,
    media,
    radio: Absent,
    wired_window: @model.NETWORK_TRIAL_SECONDS,
    station_probe: None,
    store_fault: None,
    lab_control: None,
  }
}

///|
/// Keep the virtual board's identities out of the direct device executable.
fn installed_board(
  context : @model.BootContext,
  wan~ : String? = @env.get_env_var("OPENLEPUS_WAN"),
  lan~ : String? = @env.get_env_var("OPENLEPUS_LAN"),
) -> Board raise {
  guard wan is None && lan is None else {
    fail("installed virt must not inherit Ethernet overrides")
  }
  let media : BootMedia = match context {
    Installed(Efi, _, _) | EfiRecovery => Efi
    Installed(UBoot, _, _) => UBoot
    _ => fail("unsupported installed boot context")
  }
  Board::wired(media, installed_virt_ports)
}

///|
/// The installed firmware currently targets only the isolated virt board.
/// Match both fixed virtual test NIC identities; never infer one port from
/// the other or fall back to enumeration order. Other boards need their own
/// independently validated identity source and policy.
fn installed_virt_pair(
  entries : Array[(String, String)],
) -> (String, String) raise {
  let by_address : Map[String, String] = Map([])
  for (name, address) in entries {
    guard name.has_prefix("eth") && !by_address.contains(address) else {
      fail("ambiguous virt Ethernet inventory")
    }
    by_address[address] = name
  }
  guard by_address.get("52:54:00:00:01:01") is Some(wan) &&
    by_address.get("52:54:00:00:02:01") is Some(lan) &&
    @ports.wired(wan, lan, virt=true) else {
    fail("unsupported installed virt Ethernet pair")
  }
  (wan, lan)
}

///|
async fn installed_virt_ports() -> Wired {
  let entries : Array[(String, String)] = []
  for name in @fs.readdir("/sys/class/net") {
    if name.has_prefix("eth") {
      let address = @fs.read_text("/sys/class/net/" + name + "/address")
        .trim()
        .to_owned()
      entries.push((name, address))
    }
  }
  let (wan, lan) = installed_virt_pair(entries)
  // Child service admission and later observation use this exact pair.
  @env.set_env_var("OPENLEPUS_WAN", wan)
  @env.set_env_var("OPENLEPUS_LAN", lan)
  wired_ports(
    Some(wan),
    Some(lan),
    profile=@router.prepare_lan_services(),
    virt=true,
  )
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
    ports: prepare_lab_ports,
    media: lab_media(
      @env.get_env_var("OPENLEPUS_SLOT"),
      @env.get_env_var("OPENLEPUS_BOOT"),
    ),
    radio: lab_radio(wireless_window, station == Some("verify")),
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
      station(["/sbin/ip", "link", "show", "dev", "wlan1"]) |> ignore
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
  lab_ports(wan, lan, shared=shared_lan())
}

///|
fn shared_lan() -> Bool {
  verification() && @env.get_env_var("OPENLEPUS_LAN_BRIDGE") == Some("1")
}

///|
/// Keep the logical interface name and MAC stable as hostapd adds and
/// removes its port. Both listeners and the HTTPS relay stay on the bridge.
async fn prepare_lab_ports() -> Wired {
  let ports = discover_ports()
  let lan = ports.lan
  if shared_lan() && !@fs.exists("/sys/class/net/\{lan}/bridge") {
    for
      args in [
        ["set", lan, "name", "lan-port"],
        ["add", "name", lan, "address", "52:54:00:00:02:01", "type", "bridge"],
        ["set", "lan-port", "master", lan],
        ["set", "lan-port", "up"],
      ] {
      @process.run("/sbin/ip", ["link", ..args], accepted_exit_code=c => c == 0)
      |> ignore
    }
  }
  ports
}

///|
fn lab_ports(wan : String, lan : String, shared~ : Bool = false) -> Wired {
  {
    wan,
    lan,
    services: Listeners::new(Lan),
    https: ForegroundSlot::new(),
    ntp: ForegroundSlot::new(),
    time_sources: [],
    time_revision: 0UL,
    fixture: Some({
      wireless_subnet: if shared {
        None
      } else {
        Some(lab_wireless)
      },
      dns_records: lab_dns_records,
      radio_rules: lab_radio_rules,
    }),
  }
}

///|
async fn wired_owner(
  store : Store[@model.Settings],
  recovery~ : Bool,
  defaults~ : @model.Settings = @model.Settings::initial(),
  record~ : (@model.EventKind, String?) -> Unit = (_, _) => (),
) -> Persistence[@model.Settings] {
  if recovery {
    return Persistence::new(store, defaults, false, record~)
  }
  // Wi-Fi can be configured first. Inspect the directory once
  // before either owner starts. Never read wireless credentials here.
  let entries = @fs.readdir(store.root)
  let (stored, interrupted) = store.read(entries~)
  let resuming = entries.contains(store.name + ".setup")
  let setup = match stored {
    Some(settings) => resuming && settings == defaults
    None =>
      resuming ||
      (
        !entries.contains(wireless_store.name) &&
        !entries.contains(wireless_store.name + ".prev")
      )
  }
  Persistence::new(
    store,
    stored.unwrap_or(defaults),
    interrupted,
    setup~,
    record~,
  )
}

///|
/// An interruption may leave any subset of the named records. Keep the
/// intent until all deletions have reached the volume. An arbitrary file
/// named reset must not authorize erasure.
async fn finish_reset(root : String) -> Bool {
  let marker = root + "/reset"
  guard @fs.readdir(root).contains("reset") else { return false }
  guard @fs.kind(marker, follow_symlink=false) is Regular &&
    @fs.file_size(marker) == 3L &&
    @fs.read_text(marker) == "yes" else {
    fail("invalid factory reset marker")
  }
  let wired = { ..wired_store, root, }
  let wireless = { ..wireless_store, root, }
  wired.reset()
  wireless.reset()
  for name in @dhcpd.reset_files() {
    @fs.remove(root + "/" + name, allow_missing=true)
  }
  wired.sync()
  @fs.remove(marker)
  wired.sync()
  true
}

///|
/// Both owners must wait for reset recovery before reading their records.
async fn load_wired(board : Board) -> Persistence[@model.Settings] {
  let media = board.media
  let volume : @linux.FileSystem = if media is BpiR3Sd &&
    @fs.exists("/etc/live") {
    LiveState
  } else {
    Ext4(media.settings(), restricted=false)
  }
  volume.ensure("/state", @fs.read_text("/proc/self/mounts"))
  // Complete interrupted resets before either controller reads a setting.
  if (media is (Efi | UBoot) || (media is BpiR3Sd && @router.direct_tf())) &&
    finish_reset("/state") {
    println("factory reset complete")
  }
  wired_owner(
    { ..wired_store, inject: board.store_fault, },
    defaults=if @env.get_env_var("OPENLEPUS_DEFAULT_WAN") == Some("dhcp") {
      { ..@model.Settings::initial(), wan_mode: Dhcp, }
    } else {
      @model.Settings::initial()
    },
    recovery=@router.slot() == Some(Recovery),
    record=(kind, operation) => network_log.record(Wired, kind, operation~),
  )
}

///|
/// User storage is independent of the confirmed network settings on vda2.
async fn mount_data(media : BootMedia) -> Unit {
  guard media is UBoot else { return }
  try {
    @fs.mkdir("/data", permission=0o700, allow_existing=true)
    @linux.FileSystem::Ext4("/dev/vda1", restricted=true).ensure(
      "/data",
      @fs.read_text("/proc/self/mounts"),
    )
    println("persistent data mounted")
  } catch {
    err if @async.is_being_cancelled() => raise err
    _ => println("persistent data unavailable")
  }
}
