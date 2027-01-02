///|
let lab_wireless : @model.IPv4Interface = { address: "10.43.0.1", prefix: 24, }

///|
let access_point : Daemon = Radio(
  program="hostapd",
  pid_file="/run/wifi/ap.pid",
  config_arg="/run/wifi/ap.conf",
)

///|
let station_client : Daemon = Radio(
  program="wpa_supplicant",
  pid_file="/run/wifi/sta.pid",
  config_arg="-c/run/wifi/sta.conf",
)

///|
/// Both radios belong to this guest. Only the station changes network namespace.
async fn prepare_radios(services : Listeners?) -> Unit {
  if !@fs.exists("/run/netns/station") {
    @process.run("/sbin/ip", ["netns", "add", "station"], accepted_exit_code=c => {
      c == 0
    })
    |> ignore
  }
  if @fs.exists("/sys/class/net/wlan1") {
    @netlink.move_station_radio()
  }
  // ip netns exec bind-mounts this resolver file for station processes only.
  @fs.mkdir("/etc/netns/station", recursive=true, allow_existing=true)
  @fs.write_text("/etc/netns/station/resolv.conf", "")
  if !@fs.exists("/etc/resolv.conf") {
    @fs.write_text("/etc/resolv.conf", "")
  }
  guard services is Some(services) else { return }
  services.stop()
  peer_ip(["addr", "flush", "dev", "wlan0"])
  address("wlan0", lab_wireless.cidr())
  services.launch(role => services.radio_plan(role))
}

///|
/// Startup can retry while the control socket is still being created.
async fn ap_status() -> String {
  radio_query(ApStatus) catch {
    err if @async.is_being_cancelled() => raise err
    _ => ""
  }
}

///|
async fn start_ap(name : String, password : String) -> Unit {
  let config =
    $|interface=wlan0
    $|driver=nl80211
    $|ctrl_interface=/run/wifi/ap
    $|ssid2=\{@hex.encode(@utf8.encode(name))}
    $|hw_mode=g
    $|channel=1
    $|wpa=2
    $|wpa_key_mgmt=WPA-PSK
    $|rsn_pairwise=CCMP
    $|wpa_passphrase=\{password}
  let bridge = if shared_lan() {
    "bridge=\{discover_ports().lan}\n"
  } else {
    ""
  }
  defer @async.protect_from_cancel(() => {
    @fs.remove("/run/wifi/ap.conf", allow_missing=true)
  })
  @fs.write_text("/run/wifi/ap.conf", config + "\n" + bridge, permission=0o600)
  let result = @process.run(
    "/usr/sbin/hostapd",
    ["-B", "-P", access_point.pidfile(), "/run/wifi/ap.conf"],
    stdout=Collect,
    stderr=Collect,
  )
  guard result.exit_code == 0 else { fail("AP failed to start") }
  @async.with_timeout(8000, () => {
    while ap_readiness(ap_status()) != Ready {
      @async.sleep(200)
    }
  })
  println("AP enabled")
}

///|
async fn station(args : Array[String]) -> String {
  let result = @process.run(
    "/sbin/ip",
    ["netns", "exec", "station", ..args],
    stdout=Collect,
    accepted_exit_code=c => c == 0,
  )
  result.stdout_text()
}

///|
async fn join_ap(name : String, password : String) -> Unit {
  let config =
    $|ctrl_interface=/run/wifi/sta
    $|network={
    $|  ssid=\{@hex.encode(@utf8.encode(name))}
    $|  psk="\{password}"
    $|  key_mgmt=WPA-PSK
    $|  proto=RSN
    $|  scan_freq=2412
    $|}
  defer @async.protect_from_cancel(() => {
    @fs.remove("/run/wifi/sta.conf", allow_missing=true)
  })
  @fs.write_text("/run/wifi/sta.conf", config + "\n", permission=0o600)
  station([
    "/sbin/wpa_supplicant",
    "-B",
    "-P",
    station_client.pidfile(),
    "-Dnl80211",
    "-iwlan1",
    "-c/run/wifi/sta.conf",
  ])
  |> ignore
  // The launcher can return before the background process publishes
  // its PID record. Wait for the same ownership check used by queries.
  @async.with_timeout(3000, () => {
    while !@fs.exists(station_client.pidfile()) ||
          !@fs.exists("/run/wifi/sta/wlan1") ||
          station_client.pid() is None {
      @async.sleep(50)
    }
  })
}

///|
async fn connect_station(
  name : String,
  password : String,
  verify : Bool,
) -> Unit {
  if verify {
    join_ap(name, "invalid-" + password)
    @async.with_timeout(15000, () => {
      while !radio_query(Networks)
            .split("\n")
            .any(line => {
              line.rev_split_once("\t") is Some((_, flags)) &&
              flags.contains("[TEMP-DISABLED]")
            }) {
        @async.sleep(300)
      }
    })
    guard associated(radio_query(Stations)) is Some([]) else {
      fail("unexpected association")
    }
    println("station mismatch rejected")
    station_client.stop()
  }
  {
    errdefer println("station launcher or control endpoint failed")
    join_ap(name, password)
  }
  @async.with_timeout(15000, () => {
    errdefer println("station association not verified")
    while !radio_query(StationStatus)
          .split("\n")
          .any(line => line == "wpa_state=COMPLETED") ||
          !(associated(radio_query(Stations)) is Some([_, ..])) {
      @async.sleep(300)
    }
  })
  println("station associated")
  let resolver = @fs.read_text("/etc/resolv.conf")
  let dhcp = station(["/lab", "station-lease"])
  let gateway = if shared_lan() {
    @router.active_settings().1.lan
  } else {
    lab_wireless.address
  }
  guard dhcp.split("\n").find_first(line => line.has_prefix("lease="))
    is Some(lease) &&
    lease.has_suffix("gateway=\{gateway} dns=\{gateway}") else {
    fail("invalid wireless lease")
  }
  guard @fs.read_text("/etc/resolv.conf") == resolver &&
    @fs.read_text("/etc/netns/station/resolv.conf").trim() ==
    "nameserver \{gateway}" else {
    fail("station resolver not isolated")
  }
  if verification() {
    println("station \{lease}")
  }
  println("station DHCP ready")
  if verification() && @env.get_env_var("OPENLEPUS_DNS_PROBE") == Some("verify") {
    if dhcp.contains("dns tcp wireless ready") {
      println("dns tcp wireless ready")
    } else {
      println("dns tcp wireless failed")
    }
  }
  if !verify {
    return
  }
  // The guest's LAN listener is available to the wired peer only.
  let (_, settings) = @router.active_settings()
  let admin = settings.lan
  let outcome = station(["/lab", "station-denied", admin]).trim()
  assert_eq(
    outcome.to_owned(),
    if shared_lan() {
      "timeout"
    } else {
      "refused"
    },
  )
  println("station management denied")
  probe_station()
}

///|
async fn station_denied() -> Unit {
  guard @env.args() is [_, _, ip] else { fail("missing station target") }
  let addr = @socket.Addr(@socket.IpAddr(ip[:]), 443)
  let connection = @async.with_timeout(3000, () => @socket.Tcp::connect(addr)) catch {
    @async.TimeoutError => return println("timeout")
    @os_error.OsError(_, raw_code=111, ..) => return println("refused")
    err => raise err
  }
  connection.close()
  fail("unexpected management access")
}

///|
async fn probe_station() -> Unit {
  // The offline lab still verifies association, DHCP and management
  // isolation. Failure to reach the WAN peer must not restart the radio.
  let origin = station(["/lab", "station-origin"]) catch {
    err if @async.is_being_cancelled() => raise err
    _ => return println("station probe failed")
  }
  println("station \{origin.trim()}")
}
