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
  let changes = !net.trial && net.slot != Some(Recovery)
  let restricted = match net.storage {
    Some(status) if !status.allows(None) => Some(status)
    _ => None
  }
  let scope = @service.control_scope(
    net.controller == Some(Current),
    restricted is Some(_),
  )
  fn editor(
    kind : @model.NetworkKind,
    request : @model.TrialAction?,
    deadline : Int32?,
    trial_id : String?,
  ) -> TrialView {
    if scope is ReadOnly {
      return last_trial(deadline, now)
    }
    if restricted is Some(storage) {
      // A failed write only permits retrying the affected live trial.
      guard changes &&
        deadline is Some(end) &&
        end > 0 &&
        storage.allows(Some(kind)) else {
        return last_trial(deadline, now)
      }
    } else if !changes {
      return Waiting
    }
    if deadline is Some(end) &&
      end > 0 &&
      @model.Confirmation::from_trial(trial_id, end) is None {
      return last_trial(deadline, now)
    }
    match request {
      Some(action) => Queued(action)
      None => trial_view(deadline, now)
    }
  }
  let wired = editor(Wired, net.wired_request, Some(net.deadline), net.trial_id)
  let wireless = editor(
    Wireless,
    net.wireless_request,
    net.wireless.map(w => w.deadline),
    net.wireless.bind(w => w.trial_id),
  )
  guard scope is Current else { return { ..waiting, wired, wireless, } }
  let system = net.slot is Some(_) &&
    net.release is Some(_) &&
    net.tf_operations != Some(true)
  let tf = net.tf_operations == Some(true) &&
    net.slot is None &&
    net.release is None &&
    net.boot_session is Some(session) &&
    session.length() == 36
  let ready = (system || tf) &&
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
    wired,
    wireless,
    install: system && ready && wireless_idle,
    restart: if ready && net.storage is Some(_) && wireless_idle {
      net.boot_session
    } else {
      None
    },
    reset: ready && (!tf || (wireless_idle && net.storage is Some(_))),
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
