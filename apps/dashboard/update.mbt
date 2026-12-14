///|
fn bind_update() -> Unit {
  disabled("install", true)
  disabled("accept", true)
  on_click("update-toggle", () => set_editor("update", !expanded["update"]))
  on_click("show-reset", () => attr("reset-form", "data-state", "open"))
  on_click("cancel-reset", () => {
    set_value("reset-text", "")
    attr("reset-form", "data-state", "closed")
  })
  on_click("do-reset", () => {
    if value("reset-text") != "RESET" {
      text("update-result", tr("reset_token"))
      return
    }
    submit("/api/v1/reset", "\"RESET\"", msg => {
      text("update-result", if msg == "" { tr("lost_update") } else { msg })
    })
    set_value("reset-text", "")
    attr("reset-form", "data-state", "closed")
  })
  @transfer.bind("/api/v1/update")
  on_click("accept", () => {
    submit("/api/v1/update/confirm", "{}", msg => {
      text("update-result", if msg == "" { tr("lost_update") } else { msg })
    })
  })
}

///|
fn display_update(net : @model.NetworkSample, uptime : UInt64) -> Unit {
  guard net.release is Some(version) && net.slot is Some(slot) else { return }
  text(
    "release",
    version +
    " · " +
    slot +
    (if slot == "R" {
      tr("recovery")
    } else if net.trial {
      tr("trial")
    } else {
      tr("confirmed")
    }),
  )
  disabled("accept", !net.trial)
  disabled("show-reset", net.trial || @transfer.busy())
  disabled("do-reset", net.trial || @transfer.busy())
  disabled("install", net.trial || @transfer.busy())
  disabled("bundle", net.trial || @transfer.busy())
  if net.trial {
    set_editor("update", true)
    text("update-result", "")
    text(
      "update-hint",
      tr("update_deadline", params={
        "seconds": (90 - uptime.to_int()).max(0).to_string(),
      }),
    )
  } else if slot == "R" {
    text("update-hint", tr("recovery_hint"))
  } else {
    text("update-hint", tr("update_info"))
  }
}
