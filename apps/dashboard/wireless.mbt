///|
let wireless_state : Ref[@model.WirelessStatus?] = { val: None, }

///|
fn bind_wireless() -> Unit {
  disabled("wifi-apply", true)
  disabled("wifi-confirm", true)
  on_click("wifi-apply", () => {
    let settings : @model.WirelessSettings = {
      ssid: value("wifi-ssid"),
      enabled: checked("wifi-enabled"),
      password: value("wifi-password"),
    }
    if settings.problem() is Some(problem) {
      text("wifi-result", tr(problem))
      return
    }
    set_value("wifi-password", "")
    submit("/api/v1/wireless", settings.encode(), msg => {
      text("wifi-result", if msg == "" { tr("lost") } else { msg })
    })
  })
  on_click("wifi-confirm", () => {
    if wireless_state.val is Some(s) && s.deadline > 0 {
      submit("/api/v1/wireless/confirm", s.deadline.to_string(), msg => {
        text("wifi-result", if msg == "" { tr("lost") } else { msg })
      })
    }
  })
}

///|
fn display_wireless(state : @model.WirelessStatus?, uptime : UInt64) -> Unit {
  guard state is Some(s) else {
    disabled("wifi-toggle", false)
    wireless_state.val = None
    text("wifi-state", tr("wifi_unknown"))
    text("wifi-clients", "—")
    text("wifi-name", "—")
    text("wifi-result", "")
    disabled("wifi-apply", true)
    disabled("wifi-confirm", true)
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
    set_value("wifi-ssid", s.ssid)
    set_checked("wifi-enabled", s.enabled)
    set_value("wifi-password", "")
  }
  text("wifi-state", if s.enabled { tr("enabled") } else { tr("disabled") })
  text("wifi-name", s.ssid)
  text(
    "wifi-clients",
    if s.stations.is_empty() {
      tr("no_clients")
    } else {
      tr("connected") + s.stations.join(" · ")
    },
  )
  if s.deadline > 0 {
    set_editor("wifi", true)
    text(
      "wifi-result",
      tr("deadline", params={
        "seconds": (s.deadline - uptime.to_int()).max(0).to_string(),
      }),
    )
  } else if old is None ||
    (
      old is Some(last) &&
      (last.notice != s.notice || last.deadline != s.deadline)
    ) {
    text("wifi-result", if s.notice == "" { "" } else { tr(s.notice) })
  }
  disabled("wifi-toggle", s.deadline > 0)
  disabled("wifi-apply", s.deadline > 0)
  disabled("wifi-confirm", s.deadline == 0)
  wireless_state.val = state
}
