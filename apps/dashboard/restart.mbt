///|
let reviewed_boot : Ref[String?] = Ref(None)

///|
let observed_boot : Ref[String?] = Ref(None)

///|
fn close_restart() -> Unit {
  reviewed_boot.val = None
  attr(@panels.restart.id, "data-state", "closed")
  disabled(@panels.restart.confirm.id, true)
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
      disabled(@panels.show_restart.id, session is None)
      close_restart()
    }),
  )
  on_click(@panels.show_restart.id, () => {
    guard (readings.actions)().restart is Some(session) else { return }
    reviewed_boot.val = Some(session)
    set_value(@panels.reset_text, "")
    attr(@panels.reset.id, "data-state", "closed")
    attr(RestartResult, "data-state", "idle")
    text(RestartResult, "")
    attr(@panels.restart.id, "data-state", "open")
    disabled(@panels.restart.confirm.id, false)
    focus(@panels.restart.cancel.id)
  })
  on_click(@panels.restart.cancel.id, () => {
    close_restart()
    focus(@panels.show_restart.id)
  })
  on_click(@panels.restart.confirm.id, () => {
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
