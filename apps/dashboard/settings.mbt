///|
fn post(
  path : String,
  body : String,
  done : FuncRef[(Bool, String) -> Unit],
) -> Unit = "browser" "submit"

///|
fn submit(
  action : @model.AdminAction,
  body : String,
  done : FuncRef[(Bool, String) -> Unit],
) -> Unit {
  post(action.path(), body, done)
}

///|
let current : Ref[@model.Settings?] = { val: None, }

///|
/// Remember a trial even if its first observation is read-only. Comparing
/// the candidate with the final settings alone cannot establish a save.
priv enum WiredReview {
  Unknown
  Confirmed(@model.Settings)
  Pending(@model.Confirmation, @model.Settings?)
}

///|
let trial : Ref[WiredReview] = Ref(Unknown)

///|
/// Only an apply acknowledgement carries extra guidance about where to
/// reconnect. Discard it once the controller has published the new trial.
let switching : Ref[Bool] = Ref(false)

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
  bind_reservations()
  bind_trial(
    @ui.wired_trial,
    queued=active => {
      if !active {
        switching.val = false
        text(@ui.wired_trial.result, "")
      } else if !switching.val {
        text(@ui.wired_trial.result, tr(WiredApplying))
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
        text(@ui.wired_trial.result, tr(error))
        return
      }
      switching.val = true
      submit(@ui.wired_trial.action(Apply), s.encode(), (ok, msg) => {
        if switching.val {
          text(@ui.wired_trial.result, if msg == "" { tr(Lost) } else { msg })
          switching.val = ok
        }
      })
    },
    confirm=() => {
      guard trial.val is Pending(confirmation, _) else { return }
      submit(@ui.wired_trial.action(Confirm), confirmation.encode(), (ok, msg) => {
        if !ok {
          text(@ui.wired_trial.result, if msg == "" { tr(Lost) } else { msg })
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
) -> Unit {
  if deadline > 0 {
    switching.val = false
    let confirmation : @model.Confirmation = {
      trial_id: trial_id.unwrap_or(""),
      deadline,
    }
    let previous = match trial.val {
      Confirmed(saved) if controlled => Some(saved)
      Pending(id, saved) if id == confirmation => saved
      _ => None
    }
    trial.val = Pending(confirmation, previous)
  } else if controlled && deadline == 0 {
    if trial.val is Pending(_, previous) {
      let outcome : @ui.Message = match (previous, current.val) {
        (Some(before), Some(candidate)) if before != candidate && candidate == s =>
          Saved
        (Some(before), Some(candidate)) if before != candidate && before == s =>
          Restored
        _ => TrialEnded
      }
      text(@ui.wired_trial.result, tr(outcome))
    }
    trial.val = Confirmed(s)
  }
  // A stale sample can populate a new page but cannot finish an active trial
  // or overwrite edits based on the last authoritative configuration.
  if !controlled && current.val is Some(_) {
    return
  }
  // Treat the wired plan as one unit (including its inactive WAN mode).
  // A reservation-only update should leave any other draft intact.
  if current.val.map(previous => { ..previous, reservations: s.reservations, }) !=
    Some(s) {
    text(Pool, tr(Pool(first=s.first, last=s.last)))
    for field in @ui.address_fields() {
      set_value(Address(field), field.value(s))
    }
    set_checked(SetHttp, s.allow_http)
    set_checked(SetDhcp, s.wan_mode == Dhcp)
  }
  if reservation_provider.val != native_dhcp ||
    current.val.map(previous => previous.reservations) != Some(s.reservations) {
    show_reservation_plan(s.reservations, native_dhcp)
  }
  current.val = Some(s)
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
  text(ToggleLabel(editor), if open { tr(Collapse) } else { tr(Settings) })
}
