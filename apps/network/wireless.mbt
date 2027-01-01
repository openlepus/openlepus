///|
async fn stop_radio() -> Unit {
  station_client.stop()
  access_point.stop()
  // A dead hostapd can leave its control socket behind.
  @fs.remove("/run/wifi/ap/wlan0", allow_missing=true)
  @fs.remove("/run/wifi/sta/wlan1", allow_missing=true)
  station(["/sbin/ip", "addr", "flush", "dev", "wlan1"]) |> ignore
}

///|
async fn radio_condition(s : @model.WirelessSettings) -> @model.Condition {
  if access_point.pid() is None {
    return if s.enabled { Drifted } else { Ready }
  }
  if !s.enabled {
    return Drifted
  }
  if shared_lan() && !@netlink.Policy::Station.installed() {
    return Drifted
  }
  match ap_readiness(ap_status()) {
    Ready => Ready
    Unready => Drifted
    Absent | Disabled | Unknown => Unknown
  }
}

///|
async fn apply_radio(
  services : Listeners?,
  settings : @model.WirelessSettings,
  verify~ : Bool = false,
  delay_station~ : Bool = false,
  was_disabled~ : Bool = false,
) -> Unit {
  guard settings.problem() is None && settings.password != "" else {
    fail("invalid wireless settings")
  }
  stop_radio()
  if settings.enabled {
    if services is None && !@netlink.Policy::Station.installed() {
      @netlink.Policy::Station.install()
    }
    start_ap(settings.ssid, settings.password)
    // hostapd has brought wlan0 up and reported ENABLED. Only now can
    // a local transaction verify the listener before the station joins.
    if was_disabled && services is Some(services) {
      services.resume_wireless_dns()
    }
    // In the isolated verification guest, let the simulated station arrive
    // later than one controller timeout, within the normal radio budget.
    if delay_station {
      @async.sleep(11000)
    }
    connect_station(settings.ssid, settings.password, verify)
  } else {
    peer_ip(["link", "set", "wlan0", "down"])
  }
}

///|
/// A board with no radio still renews the inventory observation. This
/// never renews the wired controller's progress record.
async fn Radio::run(self : Radio) -> Unit {
  match self {
    Managed(start, window~) => {
      let mut delay = 2000
      for ;; {
        let since = @async.now()
        start(window) catch {
          err if @async.is_being_cancelled() => raise err
          _ => {
            @router.clear_wireless()
            report_inventory(Unknown)
            println("wireless unavailable")
          }
        }
        if @async.now() - since >= 30000L {
          delay = 2000
        }
        @async.sleep(delay)
        delay = (delay * 2).min(8000)
      }
    }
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
/// The first inbox claim starts verification. A retry rotates the inbox
/// again, but only successful activation finishes the station checks.
fn lab_radio(window : Int32, verify : Bool) -> Radio {
  let pending = Ref(false)
  Managed(
    w => {
      if !@router.wireless.claim() {
        pending.val = verify
      }
      run_radio(w, pending)
    },
    window~,
  )
}

///|
/// Keep a wired router operational when the optional hardware is missing.
async fn run_radio(window : Int32, pending : Ref[Bool]) -> Unit {
  check_radio_fault()
  let mut available = simulated_radios()
  while available is (Absent | Unknown) {
    report_inventory(if available is Absent { Absent } else { Unknown })
    @async.sleep(2000)
    available = simulated_radios()
  }
  if shared_lan() {
    return wireless(window, pending, None)
  }
  @async.with_task_group(group => {
    let services = Listeners::new(Radio)
    services.attach(group)
    wireless(window, pending, Some(services))
  })
}

///|
/// The wired loop checks this owner under PID 1's change lease. The
/// wireless inbox remains present until activation publishes its trial.
let radio_owner : Ref[Persistence[@model.WirelessSettings]?] = Ref(None)

///|
/// The controller owns the deadline and the confirmed record. Closing the
/// browser or restarting the dashboard never extends the trial.
async fn wireless(
  window : Int32,
  pending : Ref[Bool],
  services : Listeners?,
) -> Unit {
  prepare_radios(services)
  let (stored, interrupted) = if @router.slot() == Some(Recovery) {
    (None, false)
  } else {
    wireless_store.read()
  }
  let verify = pending.val && stored is None
  let initial : @model.WirelessSettings = if stored is Some(value) {
    value
  } else {
    {
      enabled: true,
      ssid: "OpenLepus-Lab",
      password: @fs.read_text("/etc/wifi-initial").trim().to_owned(),
    }
  }
  let owner = Persistence::new(
    { ..wireless_store, inject: lab_fault(), },
    initial,
    interrupted,
    record=(kind, operation) => network_log.record(Wireless, kind, operation~),
  )
  radio_owner.val = Some(owner)
  async fn reapply(value : @model.WirelessSettings) -> Unit {
    @async.with_timeout(RADIO_APPLY_MS, () => {
      apply_radio(services, value, was_disabled=!owner.trial.status().0.enabled)
    })
  }
  @router.publish(Storage(Wireless, owner.state))
  apply_radio(services, initial, verify~)
  pending.val = false
  let checks = wireless_checks(services)
  let mut notice : @model.WirelessNotice = Quiet
  for ;; {
    if owner.state != RestoreFailed {
      checks.run(owner.trial)
    }
    let (active, deadline) = owner.trial.status()
    report_radio(active, deadline, owner.trial.id(), notice)
    @async.sleep(500)
    check_radio_fault()
    owner.poll(
      @router.wireless,
      ready=candidate => {
        (radio_condition(candidate) catch {
          err if @async.is_being_cancelled() => raise err
          _ => Unknown
        }) ==
        Ready
      },
      apply=reapply,
      publish=decision => {
        match decision {
          Keep => ()
          Restore(_) => notice = Restored
          Persist(_) => notice = Saved
        }
        let (active, deadline) = owner.trial.status()
        report_radio(active, deadline, owner.trial.id(), notice)
      },
    )
    let mut operation = None
    if owner.can_apply() &&
      owner.trial is Confirmed(saved) &&
      @router.wireless.request(operation=id => operation = id) is Some(change) &&
      @router.storage_allows(None) {
      owner.applying(operation)
      let candidate = if change.password == "" {
        { ..change, password: saved.password, }
      } else {
        change
      }
      try {
        @async.with_timeout(RADIO_APPLY_MS, () => {
          apply_radio(
            services,
            candidate,
            delay_station=verify,
            was_disabled=!saved.enabled,
          )
        })
        if verification() {
          lab_control(Activation)
        }
        owner.begin(candidate, uptime() + window)
        notice = Quiet
      } catch {
        err if @async.is_being_cancelled() => raise err
        _ => {
          (owner.record)(Failed, operation)
          if owner.rollback(reapply) is Restore(_) {
            notice = Reverted
          }
        }
      }
      let (current, until) = owner.trial.status()
      report_radio(current, until, owner.trial.id(), notice)
      @router.publish(Storage(Wireless, owner.state))
      @router.wireless.finish()
    }
  }
}
