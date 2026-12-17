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
    @process.run(
      "/usr/sbin/iw",
      ["phy", "phy1", "set", "netns", "name", "station"],
      accepted_exit_code=c => c == 0,
    )
    |> ignore
  }
  // ip netns exec bind-mounts this resolver file for station processes only.
  busy(["mkdir", "-p", "/etc/netns/station"])
  @fs.write_text("/etc/netns/station/resolv.conf", "")
  if !@fs.exists("/etc/resolv.conf") {
    @fs.write_text("/etc/resolv.conf", "")
  }
  guard services is Some(services) else {
    // The IPv4 input chain sees the bridge, not the incoming port. Block
    // wireless management on the bridge before hostapd attaches wlan0.
    let policy =
      #|destroy table bridge station
      #|table bridge station {
      #| chain input {
      #|  type filter hook input priority 0; policy accept;
      #|  iifname "wlan0" ether type ip tcp dport 443 drop
      #| }
      #|}
    @fs.write_text("/run/wifi/bridge.nft", policy + "\n")
    @process.run("/usr/sbin/nft", ["-f", "/run/wifi/bridge.nft"], accepted_exit_code=c => {
      c == 0
    })
    |> ignore
    return
  }
  services.stop()
  busy(["ip", "addr", "flush", "dev", "wlan0"])
  address("wlan0", lab_wireless.cidr())
  services.launch(role => services.radio_args(role))
}

///|
async fn query_ap(command : String) -> String {
  let r = @process.run(
    "/usr/bin/hostapd_cli",
    ["-p", "/run/wifi/ap", "-i", "wlan0", command],
    stdout=Collect,
    stderr=Collect,
  )
  guard r.exit_code == 0 else { fail("AP query failed") }
  r.stdout_text()
}

///|
/// Startup can retry while the control socket is still being created.
async fn ap_command(command : String) -> String {
  query_ap(command) catch {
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
  @fs.write_text("/run/wifi/ap.conf", config + "\n" + bridge, permission=0o600)
  let result = @process.run(
    "/usr/sbin/hostapd",
    ["-B", "-P", access_point.pidfile(), "/run/wifi/ap.conf"],
    stdout=Collect,
    stderr=Collect,
  )
  guard result.exit_code == 0 else { fail("AP failed to start") }
  @async.with_timeout(8000, () => {
    while !ap_command("status").contains("state=ENABLED") {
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
}

///|
async fn connect_station(
  name : String,
  password : String,
  verify : Bool,
) -> Unit {
  let cli = ["/sbin/wpa_cli", "-p", "/run/wifi/sta", "-i", "wlan1"]
  if verify {
    join_ap(name, "invalid-" + password)
    @async.with_timeout(15000, () => {
      while !station([..cli, "list_networks"]).contains("TEMP-DISABLED") {
        @async.sleep(300)
      }
    })
    guard !ap_command("all_sta").contains("[AUTHORIZED]") else {
      fail("unexpected association")
    }
    println("station mismatch rejected")
    station([..cli, "terminate"]) |> ignore
    @async.sleep(500)
  }
  join_ap(name, password)
  @async.with_timeout(15000, () => {
    while !station([..cli, "status"]).contains("wpa_state=COMPLETED") ||
          !ap_command("all_sta").contains("[AUTHORIZED]") {
      @async.sleep(300)
    }
  })
  println("station associated")
  let resolver = @fs.read_text("/etc/resolv.conf")
  let dhcp = station([
    "/bin/busybox", "udhcpc", "-i", "wlan1", "-s", "/lab", "-f", "-n", "-q", "-t",
    "10", "-T", "1", "-x", "hostname:openlepus-station",
  ])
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
  let denied = @process.run(
    "/sbin/ip",
    [
      "netns",
      "exec",
      "station",
      "/bin/busybox",
      "wget",
      "-qO-",
      "-T",
      "3",
      "http://" + admin + ":443/",
    ],
    stdout=Collect,
    stderr=Collect,
  )
  let refusal = if shared_lan() { "timed out" } else { "Connection refused" }
  guard denied.exit_code != 0 && denied.stderr_text().contains(refusal) else {
    fail("expected wireless management rejection")
  }
  println("station management denied")
  probe_station()
}

///|
async fn probe_station() -> Unit {
  let origin = station([
    "/bin/busybox", "wget", "-T", "4", "-qO-", "http://origin.test/",
  ])
  println("station \{origin.trim()}")
}
