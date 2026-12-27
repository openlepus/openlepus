///|
let reviewed_boot : Ref[String?] = Ref(None)

///|
let observed_boot : Ref[String?] = Ref(None)

///|
fn close_restart() -> Unit {
  reviewed_boot.val = None
  attr(RestartForm, "data-state", "closed")
  disabled(DoRestart, true)
}

///|
fn restart_result(state : String, message : @ui.Message) -> Unit {
  attr(RestartResult, "data-state", state)
  set_label(RestartResult, message)
}

///|
fn restart_timeout() -> Unit {
  readings.restarting.set(false)
  restart_result("unknown", RestartUnknown)
}

///|
/// A delayed HTTP response cannot replace evidence from the new boot.
/// Losing the acknowledgement leaves the outcome unknown until a fresh
/// controller snapshot arrives. Reconnection never sends another request.
let restart_reply : (Bool, String) -> Unit = (ok, message) => {
  guard readings.restarting.get() else { return }
  if ok {
    restart_result("waiting", RestartWaiting)
  } else if message.is_empty() {
    restart_result("waiting", RestartUnconfirmed)
  } else {
    schedule("restart", 0, 0, _ => ())
    readings.restarting.set(false)
    attr(RestartResult, "data-state", "rejected")
    text(RestartResult, message)
  }
}

///|
fn bind_restart() -> Unit {
  ignore(
    readings.controls(access => access.restart, session => {
      disabled(ShowRestart, session is None)
      close_restart()
    }),
  )
  on_click(ShowRestart, () => {
    guard (readings.actions)().restart is Some(session) else { return }
    reviewed_boot.val = Some(session)
    set_value(ResetText, "")
    attr(ResetForm, "data-state", "closed")
    attr(RestartResult, "data-state", "idle")
    text(RestartResult, "")
    attr(RestartForm, "data-state", "open")
    disabled(DoRestart, false)
    @browser.focus(@ui.Element::CancelRestart.id())
  })
  on_click(CancelRestart, () => {
    close_restart()
    @browser.focus(@ui.Element::ShowRestart.id())
  })
  on_click(DoRestart, () => {
    guard reviewed_boot.val is Some(restart) &&
      (readings.actions)().restart == Some(restart) else {
      return
    }
    close_restart()
    readings.restarting.set(true)
    restart_result("submitting", RestartSubmitting)
    schedule("restart", 0, 180000, _ => restart_timeout())
    let request : @model.RestartRequest = { restart, }
    submit(System(Restart), request.encode(), restart_reply)
  })
  ignore(
    @signals.watch_immediate(
      () => {
        guard readings.sample.get() is Some({ network: Some(net), .. }) &&
          net.controller == Some(Current) else {
          return None
        }
        net.boot_session
      },
      (session, _) => {
        // The relay can reconnect briefly and drop again during lease
        // handoff. A gap changes connectivity, not the boot already seen.
        guard session is Some(current) else { return }
        if observed_boot.val is Some(previous) && previous != current {
          if readings.restarting.get() {
            schedule("restart", 0, 0, _ => ())
            readings.restarting.set(false)
            restart_result("observed", RestartObserved)
          } else {
            restart_result("new-boot", NewBoot)
          }
        }
        observed_boot.val = Some(current)
      },
    ),
  )
}
