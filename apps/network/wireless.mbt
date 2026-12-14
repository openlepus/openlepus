///|
async fn stop_radio() -> Unit {
  if @fs.exists("/run/wifi/sta/wlan1") {
    station(["/sbin/wpa_cli", "-p", "/run/wifi/sta", "-i", "wlan1", "terminate"])
    |> ignore
  }
  if @fs.exists("/run/wifi/ap/wlan0") {
    let pid = @fs.read_text("/run/wifi/ap.pid").trim().to_owned()
    guard @string.parse_int(pid, radix=10) > 1 &&
      @fs.read_text("/proc/" + pid + "/comm").trim() == "hostapd" else {
      fail("invalid AP pid")
    }
    busy(["kill", pid])
  }
  @async.with_timeout(4000, () => {
    while @fs.exists("/run/wifi/ap/wlan0") || @fs.exists("/run/wifi/sta/wlan1") {
      @async.sleep(100)
    }
  })
  station(["/bin/busybox", "ip", "addr", "flush", "dev", "wlan1"]) |> ignore
}

///|
async fn apply_radio(
  settings : @model.WirelessSettings,
  verify~ : Bool = false,
) -> Unit {
  guard settings.problem() is None && settings.password != "" else {
    fail("invalid wireless settings")
  }
  stop_radio()
  if settings.enabled {
    start_ap(settings.ssid, settings.password)
    connect_station(settings.ssid, settings.password, verify)
  } else {
    busy(["ip", "link", "set", "wlan0", "down"])
  }
}

///|
/// Only authorized station records qualify, even when a lease outlives the link.
fn associated(text : String) -> Array[String] {
  let clients = []
  let mut mac = ""
  for line in text.split("\n") {
    if line.length() == 17 && line.split(":").count() == 6 {
      mac = line.to_owned()
    }
    if line.has_prefix("flags=") && line.contains("[AUTHORIZED]") && mac != "" {
      clients.push(mac)
      mac = ""
    }
  }
  clients
}

///|
async fn report_radio(
  settings : @model.WirelessSettings,
  deadline : Int32,
  notice : String,
) -> Unit {
  let live = ap_command("status").contains("state=ENABLED")
  let status : @model.WirelessStatus = {
    ssid: settings.ssid,
    enabled: live,
    stations: if live {
      associated(ap_command("all_sta"))
    } else {
      []
    },
    deadline,
    notice: if settings.enabled && !live {
      "wifi_unready"
    } else {
      notice
    },
  }
  @fs.write_text("/run/wifi/status.tmp", status.encode())
  @fs.rename("/run/wifi/status.tmp", "/run/wifi/status")
}

///|
/// The controller owns the deadline and the confirmed record. Closing the
/// browser or restarting the dashboard never extends the trial.
async fn wireless(window : Int32) -> Unit {
  prepare_radios()
  let path = "/state/wireless"
  let verify = @env.get_env_var("OPENLEPUS_STATION") == Some("verify") &&
    !@fs.exists(path)
  let mut saved : @model.WirelessSettings = if @env.get_env_var(
      "OPENLEPUS_SLOT",
    ) !=
    Some("R") &&
    @fs.exists(path) {
    @model.WirelessSettings::decode(@fs.read_text(path))
  } else {
    {
      enabled: true,
      ssid: "OpenLepus-Lab",
      password: @fs.read_text("/run/wifi/initial").trim().to_owned(),
    }
  }
  apply_radio(saved, verify~)
  let mut active = saved
  let mut deadline = 0
  let mut notice = ""
  for ;; {
    report_radio(active, deadline, notice)
    @async.sleep(500)
    if deadline > 0 && uptime() >= deadline {
      apply_radio(saved)
      deadline = 0
      active = saved
      notice = "wifi_restored"
    }
    if @fs.exists("/run/wifi/confirm") {
      let id = @fs.read_text("/run/wifi/confirm")
      @fs.remove("/run/wifi/confirm")
      if deadline > uptime() &&
        id == deadline.to_string() &&
        ap_command("status").contains("state=ENABLED") == active.enabled {
        @fs.write_text(path + ".tmp", active.encode(), permission=0o600)
        @fs.rename(path + ".tmp", path)
        busy(["sync"])
        saved = active
        deadline = 0
        notice = "wifi_saved"
      }
    }
    if deadline == 0 && @fs.exists("/run/wifi/request") {
      let change = @model.WirelessSettings::decode(
        @fs.read_text("/run/wifi/request"),
      )
      let candidate = if change.password == "" {
        { ..change, password: saved.password, }
      } else {
        change
      }
      try {
        @async.with_timeout(25000, () => apply_radio(candidate))
        active = candidate
        deadline = uptime() + window
        notice = ""
      } catch {
        _ => {
          apply_radio(saved)
          active = saved
          notice = "wifi_reverted"
        }
      }
      report_radio(active, deadline, notice)
      @fs.remove("/run/wifi/request")
    }
  }
}

///|
test "station display follows AP authorization, not association alone" {
  let records = "02:00:00:00:01:00\nflags=[AUTH][ASSOC]\n02:00:00:00:02:00\nflags=[AUTH][ASSOC][AUTHORIZED]\n"
  assert_eq(associated(records), ["02:00:00:00:02:00"])
  assert_true(associated("").is_empty())
}
