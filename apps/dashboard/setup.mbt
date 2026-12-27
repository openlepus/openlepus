///|
fn loopback() -> Bool {
  @browser.hostname() is ("127.0.0.1" | "localhost" | "[::1]")
}

///|
fn bind_setup() -> Unit {
  // A standalone wired editor still includes the reconnect instructions.
  let prompt = has(Setup)
  if prompt {
    on_click(SetupEdit, () => {
      set_editor(Wired, true)
      let target : @ui.Element = if trial.val is Pending(_, _, ..) {
        Confirm
      } else {
        Address(Lan)
      }
      @browser.focus(target.id())
    })
  }
  let interrupted = Ref(false)
  listeners.on_clear(
    readings.controls(
      actions => (actions.wired, readings.sample.get() is None),
      data => {
        let (view, disconnected) = data
        // A disconnect can hide the entire trial, including the queue. Keep
        // the links during the outage and wait for an authoritative snapshot.
        if disconnected {
          interrupted.val = true
        } else if view != Waiting {
          if interrupted.val && switching.val && view == Editable {
            clear_switching()
          }
          interrupted.val = false
        }
        if prompt {
          disabled(SetupEdit, !view.allows(Apply) && !view.allows(Confirm))
        }
      },
    ),
  )
}

///|
fn show_setup(lan : String, setup_lan : String?, pending : Bool) -> Unit {
  let state = if setup_lan is None {
    "idle"
  } else if pending {
    "review"
  } else {
    "ready"
  }
  if has(Setup) {
    attr(Setup, "data-state", state)
    text(SetupAddress, @model.management_url(lan).unwrap_or("—"))
    localized(SetupEdit, () => {
      if pending {
        tr(Review(Wired))
      } else {
        tr(SetupEdit)
      }
    })
  }
  attr(SetupGuide, "data-state", state)
  if pending || !switching.val {
    show_reconnect(lan, setup_lan, pending~)
  }
}

///|
/// Only the validated wired draft and the device's public addresses belong
/// here. A forwarding browser stays on loopback while its guest renews DHCP.
fn show_reconnect(lan : String, setup_lan : String?, pending~ : Bool) -> Unit {
  guard setup_lan is Some(original) &&
    original != lan &&
    @model.management_url(lan) is Some(next) &&
    @model.management_url(original) is Some(fallback) else {
    attr(SetupReconnect, "data-state", "idle")
    return
  }
  let forwarded = loopback()
  for (id, url) in [(@ui.Element::SetupNext, next), (SetupFallback, fallback)] {
    text(id, url)
    if !forwarded {
      attr(id, "href", url)
    }
  }
  localized(SetupRoute, () => {
    if pending {
      ""
    } else if forwarded {
      tr(SetupRelay)
    } else {
      tr(SetupReconnect)
    }
  })
  attr(SetupReconnect, "data-state", "active")
}
