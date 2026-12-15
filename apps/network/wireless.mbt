///|
async fn stop_radio() -> Unit {
  if @fs.exists("/run/wifi/sta/wlan1") {
    station(["/sbin/wpa_cli", "-p", "/run/wifi/sta", "-i", "wlan1", "terminate"])
    |> ignore
  }
  Daemon::Ap.stop()
  // A dead hostapd can leave its control socket behind.
  @fs.remove("/run/wifi/ap/wlan0", allow_missing=true)
  @async.with_timeout(4000, () => {
    while @fs.exists("/run/wifi/sta/wlan1") {
      @async.sleep(100)
    }
  })
  station(["/bin/busybox", "ip", "addr", "flush", "dev", "wlan1"]) |> ignore
}

///|
async fn radio_condition(s : @model.WirelessSettings) -> @model.Condition {
  if Daemon::Ap.pid() is None {
    return if s.enabled { Drifted } else { Ready }
  }
  if !s.enabled {
    return Drifted
  }
  match ap_readiness(ap_command("status")) {
    Ready => Ready
    Unready => Drifted
    Absent | Disabled | Unknown => Unknown
  }
}

///|
async fn apply_radio(
  settings : @model.WirelessSettings,
  verify~ : Bool = false,
  delay_station~ : Bool = false,
) -> Unit {
  guard settings.problem() is None && settings.password != "" else {
    fail("invalid wireless settings")
  }
  stop_radio()
  if settings.enabled {
    start_ap(settings.ssid, settings.password)
    // In the isolated verification guest, let the simulated station arrive
    // later than one controller timeout, within the normal radio budget.
    if delay_station {
      @async.sleep(11000)
    }
    connect_station(settings.ssid, settings.password, verify)
  } else {
    busy(["ip", "link", "set", "wlan0", "down"])
  }
}

///|
/// A board with no radio still renews the inventory observation. This
/// never renews the wired controller's progress record.
async fn Radio::run(self : Radio) -> Unit {
  match self {
    Managed(start, window~) => start(window)
    Absent =>
      for ;; {
        report_inventory(Absent)
        @async.sleep(2000)
      }
  }
}

///|
async fn report_inventory(state : @model.RadioState) -> Unit {
  let observation : @model.RadioObservation = {
    source: Inventory,
    at: @metrics.uptime_seconds(),
    state,
    stations_known: false,
  }
  @router.publish(Wireless(None, observation))
}

///|
/// Keep a wired router operational when the optional hardware is missing.
async fn run_radio(window : Int32) -> Unit {
  let mut available = simulated_radios()
  while available is (Absent | Unknown) {
    report_inventory(if available is Absent { Absent } else { Unknown })
    @async.sleep(2000)
    available = simulated_radios()
  }
  wireless(window)
}

///|
/// The controller owns the deadline and the confirmed record. Closing the
/// browser or restarting the dashboard never extends the trial.
async fn wireless(window : Int32) -> Unit {
  prepare_radios()
  let stored = if @router.slot() == Some(Recovery) {
    None
  } else {
    wireless_store.read()
  }
  let verify = @env.get_env_var("OPENLEPUS_STATION") == Some("verify") &&
    stored is None
  let initial : @model.WirelessSettings = if stored is Some(value) {
    value
  } else {
    {
      enabled: true,
      ssid: "OpenLepus-Lab",
      password: @fs.read_text("/run/wifi/initial").trim().to_owned(),
    }
  }
  apply_radio(initial, verify~)
  let mut trial : @service.Trial[@model.WirelessSettings] = Confirmed(initial)
  let checks = wireless_checks()
  let mut notice : @model.WirelessNotice = Quiet
  for ;; {
    checks.run(trial)
    let (active, deadline) = trial.status()
    report_radio(active, deadline, notice)
    @async.sleep(500)
    if trial is Pending(candidate, deadline=until, ..) {
      let confirmed = @router.wireless.take_confirmation(candidate, until) &&
        (radio_condition(candidate) catch { _ => Unknown }) == Ready
      match trial.decide(uptime(), confirmed~) {
        Keep => ()
        Restore(saved) => {
          restore(RADIO_APPLY_MS, () => apply_radio(saved))
          trial = Confirmed(saved)
          notice = Restored
        }
        Persist(value) =>
          if wireless_store.save(value) {
            trial = Confirmed(value)
            notice = Saved
          } else {
            println("wireless save failed, still pending")
          }
      }
    }
    if trial is Confirmed(saved) && @router.wireless.request() is Some(change) {
      let candidate = if change.password == "" {
        { ..change, password: saved.password, }
      } else {
        change
      }
      try {
        @async.with_timeout(RADIO_APPLY_MS, () => {
          apply_radio(candidate, delay_station=verify)
        })
        trial = Pending(candidate, saved~, deadline=uptime() + window)
        notice = Quiet
      } catch {
        _ => {
          restore(RADIO_APPLY_MS, () => apply_radio(saved))
          notice = Reverted
        }
      }
      let (current, until) = trial.status()
      report_radio(current, until, notice)
      @router.wireless.finish()
    }
  }
}
