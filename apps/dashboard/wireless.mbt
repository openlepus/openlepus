///|
let wireless_state : Ref[@model.WirelessStatus?] = { val: None, }

///|
fn bind_wireless() -> Unit {
  bind_trial(
    @ui.wireless_trial,
    queued=active => {
      let notice = wireless_state.val.map(s => s.notice).unwrap_or(Unknown)
      text(
        @ui.wireless_trial.result,
        if active {
          tr(WifiApplying)
        } else {
          tr(Notice(notice))
        },
      )
    },
    toggle=() => toggle_editor(Wireless),
    apply=() => {
      let settings : @model.WirelessSettings = {
        ssid: value(WifiSsid),
        enabled: checked(WifiEnabled),
        password: value(WifiPassword),
      }
      if settings.problem() is Some(problem) {
        text(@ui.wireless_trial.result, tr(Problem(problem)))
        return
      }
      set_value(WifiPassword, "")
      submit(
        @ui.wireless_trial.action(Apply),
        settings.encode(),
        wireless_reply,
      )
    },
    confirm=() => {
      if wireless_state.val is Some(s) && s.deadline > 0 {
        submit(
          @ui.wireless_trial.action(Confirm),
          s.deadline.to_string(),
          wireless_reply,
        )
      }
    },
  )
}

///|
let wireless_reply : FuncRef[(Bool, String) -> Unit] = (ok, msg) => {
  if !ok {
    text(@ui.wireless_trial.result, if msg == "" { tr(Lost) } else { msg })
  }
}

///|
fn display_wireless(state : @model.WirelessStatus?) -> Unit {
  guard state is Some(s) else {
    wireless_state.val = None
    text(WifiState, tr(WifiUnknown))
    attr(WifiState, "data-state", "unknown")
    text(WifiClients, "—")
    text(WifiName, "—")
    text(@ui.wireless_trial.result, "")
    return
  }
  let old = wireless_state.val
  if old is None ||
    (
      old is Some(last) &&
      (
        last.ssid != s.ssid ||
        last.enabled != s.enabled ||
        last.deadline != s.deadline
      )
    ) {
    set_value(WifiSsid, s.ssid)
    set_checked(WifiEnabled, s.enabled)
    set_value(WifiPassword, "")
  }
  text(WifiState, if s.enabled { tr(Enabled) } else { tr(Disabled) })
  attr(WifiState, "data-state", if s.enabled { "up" } else { "down" })
  text(WifiName, s.ssid)
  text(
    WifiClients,
    if s.stations.is_empty() {
      tr(NoClients)
    } else {
      tr(Connected) + s.stations.join(" · ")
    },
  )
  if s.deadline == 0 &&
    (
      old is None ||
      (
        old is Some(last) &&
        (last.notice != s.notice || last.deadline != s.deadline)
      )
    ) {
    text(@ui.wireless_trial.result, tr(Notice(s.notice)))
  }
  wireless_state.val = state
}
