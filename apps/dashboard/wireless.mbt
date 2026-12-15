///|
let wireless_state : Ref[@model.WirelessStatus?] = { val: None, }

///|
/// A trial can start and end between authoritative radio observations.
let wireless_review : Ref[Bool] = Ref(false)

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
      if wireless_state.val is Some(s) &&
        s.deadline > 0 &&
        s.trial_id is Some(trial_id) {
        let confirmation : @model.Confirmation = {
          trial_id,
          deadline: s.deadline,
        }
        submit(
          @ui.wireless_trial.action(Confirm),
          confirmation.encode(),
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
fn display_wireless(state : @model.WirelessStatus?, controlled : Bool) -> Unit {
  if state is Some({ deadline, .. }) && deadline > 0 {
    wireless_review.val = true
  }
  // A partial or changed record from an unavailable owner must not replace
  // the editor's baseline, clear the password draft or announce an outcome.
  let old = wireless_state.val
  let visible = if !controlled && old is Some(_) { old } else { state }
  // A missing observation cannot erase a draft or resolve a trial.
  guard visible is Some(s) else { return }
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
  if controlled &&
    s.deadline == 0 &&
    (
      wireless_review.val ||
      old is None ||
      (old is Some(last) && last.notice != s.notice)
    ) {
    let message : @ui.Message = if wireless_review.val && s.notice == Quiet {
      TrialEnded
    } else {
      Notice(s.notice)
    }
    text(@ui.wireless_trial.result, tr(message))
    wireless_review.val = false
  }
  wireless_state.val = visible
}
