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
fn restart_result(state : String, message : String) -> Unit {
  attr(RestartResult, "data-state", state)
  text(RestartResult, message)
}

///|
fn restart_timeout() -> Unit {
  readings.restarting.set(false)
  restart_result("unknown", tr(RestartUnknown))
}

///|
/// A delayed HTTP response cannot replace evidence from the new boot.
/// Losing the acknowledgement leaves the outcome unknown until a fresh
/// controller snapshot arrives. Reconnection never sends another request.
let restart_reply : FuncRef[(Bool, String) -> Unit] = (ok, message) => {
  guard readings.restarting.get() else { return }
  if ok {
    restart_result("waiting", tr(RestartWaiting))
  } else if message.is_empty() {
    restart_result("waiting", tr(RestartUnconfirmed))
  } else {
    schedule("restart", 0, 0, _ => ())
    readings.restarting.set(false)
    restart_result("rejected", message)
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
    restart_result("idle", "")
    attr(RestartForm, "data-state", "open")
    disabled(DoRestart, false)
    focus(@ui.Element::CancelRestart.id())
  })
  on_click(CancelRestart, () => {
    close_restart()
    focus(@ui.Element::ShowRestart.id())
  })
  on_click(DoRestart, () => {
    guard reviewed_boot.val is Some(restart) &&
      (readings.actions)().restart == Some(restart) else {
      return
    }
    close_restart()
    readings.restarting.set(true)
    restart_result("submitting", tr(RestartSubmitting))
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
            restart_result("observed", tr(RestartObserved))
          } else {
            restart_result("new-boot", tr(NewBoot))
          }
        }
        observed_boot.val = Some(current)
      },
    ),
  )
}
