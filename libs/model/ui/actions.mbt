///|
/// Project the authoritative snapshot into the actions an operator may take.
/// A missing snapshot is read-only. Local uploads cover the interval before
/// the device has accepted the request. The service rechecks every command.
#derive(Eq, Debug)
pub struct Actions {
  wired : TrialView
  wireless : TrialView
  install : Bool
  restart : String?
  reset : Bool
  accept : Bool
}

///|
let waiting : Actions = {
  wired: Waiting,
  wireless: Waiting,
  install: false,
  restart: None,
  reset: false,
  accept: false,
}

///|
pub fn actions(values : @model.Values?, uploading~ : Bool = false) -> Actions {
  guard !uploading &&
    values
    is Some(
      {
        network: Some(net),
        uptime_seconds: Some(now),
        maintenance: Some(Idle),
        ..
      },
    ) else {
    return waiting
  }
  if net.controller != Some(Current) {
    return {
      ..waiting,
      wired: last_trial(Some(net.deadline), now),
      wireless: last_trial(net.wireless.map(w => w.deadline), now),
    }
  }
  let system = net.slot is Some(_) && net.release is Some(_)
  let changes = !net.trial && net.slot != Some(Recovery)
  if net.storage is Some(status) && !status.allows(None) {
    return {
      ..waiting,
      wired: if changes && status.allows(Some(Wired)) && net.deadline > 0 {
        editor_view(net.wired_request, Some(net.deadline), net.trial_id, now)
      } else {
        last_trial(Some(net.deadline), now)
      },
      wireless: if changes &&
        status.allows(Some(Wireless)) &&
        net.wireless is Some({ deadline, .. }) &&
        deadline > 0 {
        editor_view(
          net.wireless_request,
          Some(deadline),
          net.wireless.bind(w => w.trial_id),
          now,
        )
      } else {
        last_trial(net.wireless.map(w => w.deadline), now)
      },
    }
  }
  let ready = system &&
    net.deadline == 0 &&
    !net.trial &&
    net.wired_request is None &&
    net.wireless_request is None
  let wireless_idle = net.wireless is Some({ deadline: 0, .. }) ||
    (
      net.wireless is None &&
      net.evidence is Some(clock) &&
      clock.radio is Some({ source: Inventory, stations_known: false, .. }) &&
      clock.radio_state(net.controller, net.wireless_request, now).0 == Absent
    )
  {
    wired: if changes {
      editor_view(net.wired_request, Some(net.deadline), net.trial_id, now)
    } else {
      Waiting
    },
    wireless: if changes {
      editor_view(
        net.wireless_request,
        net.wireless.map(w => w.deadline),
        net.wireless.bind(w => w.trial_id),
        now,
      )
    } else {
      Waiting
    },
    install: ready && wireless_idle,
    restart: if ready && net.storage is Some(_) && wireless_idle {
      net.boot_session
    } else {
      None
    },
    reset: ready,
    accept: system && net.trial && now < @model.SYSTEM_TRIAL_SECONDS.to_uint64(),
  }
}

///|
/// The device clock can advance while the controller is unavailable. Keep
/// the original deadline visible without claiming confirmation or rollback.
fn last_trial(deadline : Int32?, now : UInt64) -> TrialView {
  match trial_view(deadline, now) {
    Pending(remaining~) => Unverified(remaining~)
    _ => Waiting
  }
}

///|
fn editor_view(
  request : @model.TrialAction?,
  deadline : Int32?,
  trial_id : String?,
  now : UInt64,
) -> TrialView {
  if deadline is Some(end) && end > 0 && trial_id.unwrap_or("").is_empty() {
    return last_trial(deadline, now)
  }
  match request {
    Some(action) => Queued(action)
    None => trial_view(deadline, now)
  }
}

///|
pub fn Locale::maintenance_text(
  self : Locale,
  stage : @model.Maintenance,
) -> String {
  let (zh, en) = match stage {
    Idle => return ""
    Receiving =>
      ("设备正在接收镜像", "Receiving image on the device…")
    Writing(percent~) =>
      (
        "正在写入系统镜像 · \{percent}%",
        "Writing system image · \{percent}%",
      )
    Verifying =>
      ("设备正在校验镜像", "Verifying image on the device…")
    Confirming => ("正在确认当前系统", "Confirming this system…")
    Restarting => ("设备正在重启", "Restarting the device…")
    Resetting => ("正在恢复出厂设置", "Restoring factory settings…")
  }
  if self == En {
    en
  } else {
    zh
  }
}
