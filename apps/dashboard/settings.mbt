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
fn bind_settings() -> Unit {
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
      let s : @model.Settings = {
        wan: value(Address(Wan)),
        gateway: value(Address(Gateway)),
        lan: value(Address(Lan)),
        first: value(Address(First)),
        last: value(Address(Last)),
        allow_http: checked(SetHttp),
      }
      if s.problem() is Some(error) {
        text(@ui.wired_trial.result, tr(Problem(error)))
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
  if current.val != Some(s) {
    text(Pool, tr(Pool(first=s.first, last=s.last)))
    for field in @ui.address_fields() {
      set_value(Address(field), field.value(s))
    }
    set_checked(SetHttp, s.allow_http)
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
