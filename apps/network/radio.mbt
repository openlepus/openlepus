///|
/// Both radios belong to this guest. Only the station changes network namespace.
async fn prepare_radios() -> Unit {
  @process.run("/sbin/ip", ["netns", "add", "station"], accepted_exit_code=c => {
    c == 0
  })
  |> ignore
  @process.run(
    "/usr/sbin/iw",
    ["phy", "phy1", "set", "netns", "name", "station"],
    accepted_exit_code=c => c == 0,
  )
  |> ignore
  // ip netns exec bind-mounts this resolver file for station processes only.
  busy(["mkdir", "-p", "/etc/netns/station"])
  @fs.write_text("/etc/netns/station/resolv.conf", "")
  if !@fs.exists("/etc/resolv.conf") {
    @fs.write_text("/etc/resolv.conf", "")
  }
  address("wlan0", "10.43.0.1/24")
  @process.run(
    "/usr/sbin/dnsmasq",
    [
      "-C", "/dev/null", "--no-resolv", "--no-hosts", "--interface=wlan0", "--except-interface=lo",
      "--bind-interfaces", "--user=nobody", "--group=nobody", "--host-record=origin.test,192.0.2.1",
      "--local=/test/", "--dhcp-range=10.43.0.20,10.43.0.80,1h", "--dhcp-leasefile=/run/wlan.leases",
      "--pid-file=/run/wlan.pid", "--log-facility=-",
    ],
    accepted_exit_code=c => c == 0,
  )
  |> ignore
}

///|
async fn ap_command(command : String) -> String {
  let r = @process.run(
    "/usr/bin/hostapd_cli",
    ["-p", "/run/wifi/ap", "-i", "wlan0", command],
    stdout=Collect,
    stderr=Collect,
  )
  if r.exit_code == 0 {
    r.stdout_text()
  } else {
    ""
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
  @fs.write_text("/run/wifi/ap.conf", config + "\n", permission=0o600)
  let result = @process.run(
    "/usr/sbin/hostapd",
    ["-B", "-P", "/run/wifi/ap.pid", "/run/wifi/ap.conf"],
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
    "/sbin/wpa_supplicant", "-B", "-Dnl80211", "-iwlan1", "-c/run/wifi/sta.conf",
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
  guard dhcp.contains("gateway=10.43.0.1 dns=10.43.0.1") else {
    fail("invalid wireless lease")
  }
  guard @fs.read_text("/etc/resolv.conf") == resolver &&
    @fs.read_text("/etc/netns/station/resolv.conf").trim() ==
    "nameserver 10.43.0.1" else {
    fail("station resolver not isolated")
  }
  println("station DHCP ready")
  if !verify {
    return
  }
  // The guest's LAN listener is available to the wired peer only.
  let admin = @fs.read_text("/run/ports").split(" ").to_array()[3]
    .before("/")
    .unwrap()
    .to_owned()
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
  guard denied.exit_code != 0 &&
    denied.stderr_text().contains("Connection refused") else {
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
