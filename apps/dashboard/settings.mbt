///|
fn post(
  path : String,
  body : String,
  done : (Bool, String) -> Unit,
  ticket : Int32,
  linked : (Int32, String) -> Bool,
) -> Unit {
  requests.keep(
    @transport.request("POST", path, body, 15000, 1048576, (
      status,
      message,
      code,
      operation,
    ) => {
      if linked(ticket, operation) {
        done(
          status >= 200 && status < 300 && !code.is_empty(),
          if code.is_empty() {
            ""
          } else {
            message
          },
        )
      }
    }),
  )
}

///|
fn submit(
  action : @model.AdminAction,
  body : String,
  done : (Bool, String) -> Unit,
) -> Unit {
  let editor : @ui.Editor = match action {
    Configure(Wired, _) => Wired
    Configure(Wireless, _) => Wireless
    System(_) => System
    ServiceRestart
    | ServiceResult
    | ManagerRestart
    | ManagerResult
    | NetworkRestart
    | NetworkResult => System
  }
  post(action.path(), body, done, begin_operation(editor), (ticket, id) => {
    link_operation(ticket, id)
  })
}

///|
/// Last plan used to populate the form. Unsaved values stay in its inputs.
priv struct WiredBaseline {
  settings : @model.Settings
  native_dhcp : Bool
}

///|
let wired_baseline : Ref[WiredBaseline?] = Ref(None)

///|
/// Remember a trial even if its first observation is read-only. Comparing
/// the candidate with the final settings alone cannot establish a save.
priv enum WiredReview {
  Unknown
  Confirmed(@model.Settings)
  Pending(
    @model.Confirmation?,
    @model.Settings?,
    setup~ : (String, @model.Settings)?,
  )
}

///|
/// Only carry the earlier settings across observations of one activation.
/// Setup has separate evidence from the device's original LAN address.
fn WiredReview::pending(
  self : WiredReview,
  activation : @model.Confirmation?,
  controlled~ : Bool,
  setup~ : (String, @model.Settings)?,
) -> WiredReview {
  let previous = match (self, activation) {
    (Confirmed(saved), Some(_)) if controlled => Some(saved)
    (Pending(Some(id), saved, ..), Some(next)) if id == next => saved
    _ => None
  }
  Pending(activation, previous, setup~)
}

///|
let trial : Ref[WiredReview] = Ref(Unknown)

///|
/// Only an apply acknowledgement carries extra guidance about where to
/// reconnect. Discard it once the controller has published the new trial.
let switching : Ref[Bool] = Ref(false)

///|
fn clear_switching() -> Unit {
  switching.val = false
  attr(SetupReconnect, "data-state", "idle")
  text(@ui.wired_trial.result, "")
}

///|
/// Keep incomplete drafts editable. A non-canonical value becomes an invalid
/// prefix for the same localized validation as a submitted integer.
fn prefix_length(input : String) -> Int32 {
  guard input.length() <= 2 && input.iter().all(c => c.is_ascii_digit()) else {
    return 0
  }
  let n = @string.parse_int(input, radix=10) catch { _ => return 0 }
  if n.to_string() == input {
    n
  } else {
    0
  }
}

///|
fn wired_problem(
  settings : @model.Settings,
  network : @model.NetworkSample,
) -> @ui.Message? {
  let allowed = match network.dhcp {
    None => settings.retains_reservations(network.settings)
    Some(status) =>
      status.storage == Ready ||
      settings.reservations == network.settings.reservations
  }
  guard allowed else { return Some(Problem(ReservationUnavailable)) }
  if settings.problem(
      wireless=network.wireless_subnet,
      rollback_lan=Some(network.settings.lan),
    )
    is Some(problem) {
    return Some(Problem(problem))
  }
  let epoch = network.evidence.bind(evidence => evidence.wired_dhcp_epoch)
  if settings.lease_conflict(
      network.leases,
      epoch,
      existing=network.settings.reservations,
    ) {
    return if settings.reservations.is_empty() {
      Some(LeaseConflict)
    } else {
      Some(Problem(ReservationConflict))
    }
  }
  None
}

///|
fn bind_settings() -> Unit {
  bind_setup()
  bind_reservations()
  bind_trial(
    @ui.wired_trial,
    queued=active => {
      if !active {
        clear_switching()
      } else if !switching.val {
        set_label(@ui.wired_trial.result, WiredApplying)
      }
    },
    toggle=() => toggle_editor(Wired),
    apply=() => {
      guard readings.sample.get() is Some({ network: Some(network), .. }) else {
        return
      }
      // Never persist a hidden, incomplete static draft or the observed lease.
      let base = if checked(SetDhcp) {
        { ..network.settings, wan_mode: Dhcp, }
      } else {
        {
          ..network.settings,
          wan_mode: Static,
          wan: value(Address(Wan)),
          wan_prefix: prefix_length(value(Address(WanPrefix))),
          gateway: value(Address(Gateway)),
          resolver: value(Address(Resolver)),
        }
      }
      let s : @model.Settings = {
        ..base,
        lan: value(Address(Lan)),
        lan_prefix: prefix_length(value(Address(LanPrefix))),
        first: value(Address(First)),
        last: value(Address(Last)),
        reservations: reservation_draft(normalize=true),
        allow_http: checked(SetHttp),
      }
      if wired_problem(s, network) is Some(error) {
        attr(SetupReconnect, "data-state", "idle")
        set_label(@ui.wired_trial.result, error)
        return
      }
      switching.val = true
      show_reconnect(s.lan, network.setup_lan, pending=false)
      submit(@ui.wired_trial.action(Apply), s.encode(), (ok, msg) => {
        if switching.val {
          localized(@ui.wired_trial.result, () => {
            if msg == "" {
              tr(Lost)
            } else {
              msg
            }
          })
          switching.val = ok
          if !ok && msg != "" {
            attr(SetupReconnect, "data-state", "idle")
          }
        }
      })
    },
    confirm=() => {
      guard trial.val is Pending(Some(confirmation), _, ..) else { return }
      submit(@ui.wired_trial.action(Confirm), confirmation.encode(), (ok, msg) => {
        if !ok {
          localized(@ui.wired_trial.result, () => {
            if msg == "" {
              tr(Lost)
            } else {
              msg
            }
          })
        }
      })
    },
  )
}

///|
fn update_settings(
  s : @model.Settings,
  deadline : Int32,
  trial_id : String?,
  controlled : Bool,
  native_dhcp : Bool,
  setup_lan : String?,
) -> Unit {
  let current = wired_baseline.val.map(b => b.settings)
  if deadline > 0 {
    switching.val = false
    let confirmation = @model.Confirmation::from_trial(trial_id, deadline)
    trial.val = trial.val.pending(
      confirmation,
      controlled~,
      setup=setup_lan.map(lan => (lan, s)),
    )
  } else if controlled && deadline == 0 {
    if trial.val is Pending(_, previous, setup~) {
      // Another browser may have confirmed a different plan during a gap.
      // Finishing setup alone does not establish that this candidate won.
      let outcome : @ui.Message = match (setup, previous, current) {
        (Some((_, candidate)), _, _) if setup_lan is None && candidate == s =>
          Saved
        (Some((original, _)), _, _) if setup_lan == Some(original) &&
          s.lan == original => Restored
        (None, Some(before), Some(candidate)) if before != candidate &&
          candidate == s => Saved
        (None, Some(before), Some(candidate)) if before != candidate &&
          before == s => Restored
        _ => TrialEnded
      }
      set_label(@ui.wired_trial.result, outcome)
    }
    trial.val = Confirmed(s)
  }
  // A stale sample can populate a new page but cannot finish an active trial
  // or overwrite edits based on the last authoritative configuration.
  if !controlled && current is Some(_) {
    return
  }
  show_setup(s.lan, setup_lan, deadline > 0)
  // Treat the wired plan as one unit (including its inactive WAN mode).
  // A reservation-only update should leave any other draft intact.
  if current.map(previous => { ..previous, reservations: s.reservations, }) !=
    Some(s) {
    set_label(Pool, Pool(first=s.first, last=s.last))
    for field in @ui.address_fields() {
      set_value(Address(field), field.value(s))
    }
    set_checked(SetHttp, s.allow_http)
    set_checked(SetDhcp, s.wan_mode == Dhcp)
  }
  if wired_baseline.val.map(b => b.native_dhcp) != Some(native_dhcp) ||
    current.map(previous => previous.reservations) != Some(s.reservations) {
    show_reservation_plan(s.reservations, native_dhcp)
  }
  wired_baseline.val = Some({ settings: s, native_dhcp, })
}

///|
let expanded : @set.Set[@ui.Editor] = @set.Set([])

///|
fn set_editor(editor : @ui.Editor, open : Bool) -> Unit {
  if expanded.contains(editor) == open {
    return
  }
  if open {
    expanded.insert(editor)
  } else {
    expanded.remove(editor)
  }
  attr(Toggle(editor), "aria-expanded", open.to_string())
  localized(ToggleLabel(editor), () => {
    if open {
      tr(Collapse)
    } else {
      tr(Settings)
    }
  })
  // A pending reply still needs to settle its controls, even when collapsed.
  if !open && operations.get(editor) is Some({ awaiting: false, .. }) {
    operations.remove(editor)
  }
  render_operations()
}
