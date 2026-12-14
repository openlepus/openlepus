///|
fn value(id : String) -> String = "browser" "value"

///|
fn set_value(id : String, value : String) -> Unit = "browser" "setValue"

///|
fn checked(id : String) -> Bool = "browser" "checked"

///|
fn set_checked(id : String, value : Bool) -> Unit = "browser" "setChecked"

///|
fn disabled(id : String, value : Bool) -> Unit = "browser" "disabled"

///|
fn submit(
  path : String,
  body : String,
  done : FuncRef[(String) -> Unit],
) -> Unit = "browser" "submit"

///|
let current : Ref[@model.Settings?] = { val: None, }

///|
let trial : Ref[Int32] = { val: 0, }

///|
fn bind_settings() -> Unit {
  if has("update-toggle") {
    bind_update()
  }
  on_click("wired-toggle", () => set_editor("wired", !expanded["wired"]))
  on_click("wifi-toggle", () => set_editor("wifi", !expanded["wifi"]))
  disabled("confirm", true)
  disabled("apply", true)
  on_click("apply", () => {
    let s : @model.Settings = {
      wan: value("set-wan"),
      gateway: value("set-gateway"),
      lan: value("set-lan"),
      first: value("set-first"),
      last: value("set-last"),
      allow_http: checked("set-http"),
    }
    if s.problem() is Some(error) {
      text("result", tr(error))
      return
    }
    submit("/api/v1/config", s.encode(), msg => {
      text("result", if msg == "" { tr("lost") } else { msg })
    })
  })
  on_click("confirm", () => {
    submit("/api/v1/confirm", trial.val.to_string(), msg => {
      text("result", if msg == "" { tr("lost") } else { msg })
    })
  })
}

///|
fn update_settings(net : @model.NetworkSample, uptime : UInt64) -> Unit {
  let s = net.settings
  if current.val != Some(s) {
    for
      (id, v) in [
        ("wan", s.wan),
        ("gateway", s.gateway),
        ("lan", s.lan),
        ("first", s.first),
        ("last", s.last),
      ] {
      set_value("set-" + id, v)
    }
    set_checked("set-http", s.allow_http)
  }
  if net.deadline > 0 {
    set_editor("wired", true)
    text(
      "result",
      tr("deadline", params={
        "seconds": (net.deadline - uptime.to_int()).max(0).to_string(),
      }),
    )
  } else if trial.val > 0 {
    text(
      "result",
      if current.val == Some(s) {
        tr("saved")
      } else {
        tr("restored")
      },
    )
  }
  trial.val = net.deadline
  current.val = Some(s)
  disabled("wired-toggle", net.deadline > 0)
  disabled("apply", net.deadline > 0)
  disabled("confirm", net.deadline == 0)
}

///|
let expanded : Map[String, Bool] = {
  "wired": false,
  "wifi": false,
  "update": false,
}

///|
fn set_editor(name : String, open : Bool) -> Unit {
  if expanded[name] == open {
    return
  }
  expanded[name] = open
  attr(name + "-toggle", "aria-expanded", open.to_string())
  text(name + "-toggle", if open { tr("collapse") } else { tr("settings") })
}
