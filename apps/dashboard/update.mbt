///|
let reset_session : Ref[String?] = Ref(None)

///|
fn bind_update() -> Unit {
  bind_restart()
  let tf = !has(Firmware(Install))
  if !tf {
    bind_disk_sample()
  }
  if tf {
    ignore(
      readings.network(net => net.tf_build, build => {
        localized(Release, () => {
          match build {
            Some(label) => tr(TfBuild(label~))
            None => tr(BuildUnavailable)
          }
        })
      }),
    )
    ignore(
      readings.controls(access => access.restart, _ => {
        reset_session.val = None
        set_value(ResetText, "")
        attr(ResetForm, "data-state", "closed")
      }),
    )
  }
  if has(OpenSystem) {
    on_click(OpenSystem, () => {
      set_editor(System, true)
      @browser.focus(@ui.Element::Panel(System).id())
    })
  }
  on_click(Toggle(System), () => {
    close_restart()
    toggle_editor(System)
  })
  on_click(ShowReset, () => {
    if !has(Firmware(Install)) {
      guard (readings.actions)().restart is Some(session) else { return }
      reset_session.val = Some(session)
    }
    close_restart()
    attr(ResetForm, "data-state", "open")
    @browser.focus(@ui.Element::ResetText.id())
  })
  on_click(CancelReset, () => {
    set_value(ResetText, "")
    attr(ResetForm, "data-state", "closed")
    @browser.focus(@ui.Element::ShowReset.id())
  })
  on_click(DoReset, () => {
    if value(ResetText) != @model.RESET_CONFIRMATION {
      set_label(Firmware(UpdateResult), ResetToken)
      return
    }
    if !has(Firmware(Install)) {
      guard reset_session.val is Some(session) &&
        (readings.actions)().restart == Some(session) else {
        return
      }
      reset_session.val = None
      readings.restarting.set(true)
      restart_result("submitting", RestartSubmitting)
      schedule("restart", 0, 180000, _ => restart_timeout())
      submit(System(Reset), @model.tf_reset_body(session), restart_reply)
    } else {
      submit(System(Reset), @model.reset_body(), (ok, msg) => {
        if !ok {
          localized(Firmware(UpdateResult), () => {
            if msg == "" {
              tr(LostUpdate)
            } else {
              msg
            }
          })
        }
      })
    }
    set_value(ResetText, "")
    attr(ResetForm, "data-state", "closed")
  })
  if tf {
    return
  }
  let upload = Ref(0)
  @transfer.bind(
    @model.AdminAction::System(Install).path(),
    on_display=(id, format) => {
      localized(Firmware(id), () => format(locale.get()))
    },
    on_busy=busy => {
      if busy {
        upload.val = begin_operation(System)
      }
      readings.uploading.set(busy)
    },
    on_receipt=id => ignore(link_operation(upload.val, id)),
  )
  on_click(Accept, () => {
    submit(System(Confirm), "{}", (ok, msg) => {
      if !ok {
        localized(Firmware(UpdateResult), () => {
          if msg == "" {
            tr(LostUpdate)
          } else {
            msg
          }
        })
      }
    })
  })
}

///|
let last_boot : Ref[(String, @model.BootSlot, Bool)?] = Ref(None)

///|
fn display_update(
  release : String?,
  slot : @model.BootSlot?,
  pending : Bool,
  uptime : UInt64,
) -> Unit {
  guard release is Some(version) && slot is Some(slot) else { return }
  let boot = (version, slot, pending)
  if last_boot.val is Some(previous) && previous != boot {
    text(Firmware(UpdateResult), "")
  }
  last_boot.val = Some(boot)
  localized(Release, () => {
    version +
    " · " +
    slot.name() +
    (if slot == Recovery {
      tr(Recovery)
    } else if pending {
      tr(Trial)
    } else {
      tr(Confirmed)
    })
  })
  let remaining = @model.SYSTEM_TRIAL_SECONDS.to_uint64() -
    uptime.min(@model.SYSTEM_TRIAL_SECONDS.to_uint64())
  disabled(Toggle(System), pending)
  show_review(System, if pending { Some(remaining) } else { None })
  if pending {
    set_editor(System, true)
    set_label(UpdateHint, UpdateDeadline(seconds=remaining.to_string()))
  } else if slot == Recovery {
    set_label(UpdateHint, RecoveryHint)
  } else {
    set_label(UpdateHint, UpdateInfo)
  }
}

///|
fn display_maintenance(
  stage : @model.Maintenance,
  fallback~ : Bool = false,
) -> Unit {
  localized(Maintenance, () => locale.get().maintenance_text(stage))
  @browser.progress(
    @ui.FirmwareElement::WriteProgress.id(),
    if stage is Writing(percent~) {
      percent
    } else {
      -1
    },
  )
  attr(Status, "data-progress", (fallback && stage != Idle).to_string())
}

///|
fn bind_system_readings() -> Unit {
  fn enable(ids : Array[@ui.Element], allowed : (@ui.Actions) -> Bool) -> Unit {
    listeners.on_clear(
      readings.controls(allowed, available => {
        for id in ids {
          disabled(id, !available)
        }
      }),
    )
  }
  if has(Firmware(Install)) {
    enable([Firmware(Install), Firmware(Bundle)], access => access.install)
    enable([Accept], access => access.accept)
  }
  enable([ShowReset, DoReset], access => access.reset)
  listeners.on_clear(
    readings.observe(values => values.maintenance, stage => {
      display_maintenance(stage)
      if operations.contains(System) {
        render_operations()
      }
    }),
  )
  listeners.on_clear(
    readings.timed(
      (net, uptime) => {
        (net.release, net.slot, net.trial, if net.trial { uptime } else { 0UL })
      },
      data => display_update(data.0, data.1, data.2, data.3),
    ),
  )
}
