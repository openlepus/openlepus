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
let trial : Ref[Int32] = { val: 0, }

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
      submit(@ui.wired_trial.action(Confirm), trial.val.to_string(), (ok, msg) => {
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
  controlled : Bool,
) -> Unit {
  // A stale sample can populate a new page but cannot finish an active trial
  // or overwrite edits based on the last authoritative configuration.
  if !controlled && current.val is Some(_) {
    return
  }
  if deadline > 0 {
    switching.val = false
  }
  if current.val != Some(s) {
    text(Pool, tr(Pool(first=s.first, last=s.last)))
    for field in @ui.address_fields() {
      set_value(Address(field), field.value(s))
    }
    set_checked(SetHttp, s.allow_http)
  }
  if deadline == 0 && trial.val > 0 {
    text(
      @ui.wired_trial.result,
      if current.val == Some(s) {
        tr(Saved)
      } else {
        tr(Restored)
      },
    )
  }
  trial.val = deadline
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
