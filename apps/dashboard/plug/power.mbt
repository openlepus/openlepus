///|
fn mount_power() -> Unit {
  let mut digits = ""
  for i in 0..<6 {
    let n = i + 1
    let label = t("PIN digit \{n} of 6", "PIN 第 \{n} 位，共 6 位")
    digits += "<input data-l-aria-label=\"PIN 第 \{n} 位，共 6 位\" aria-label=\"\{label}\" inputmode=\"numeric\" pattern=\"[0-9]\" maxlength=\"1\" required type=\"password\" autocomplete=\"off\">"
  }
  let relay = "<div class=\"relay\"><div><strong id=\"relay-state\">—</strong><small id=\"relay-kind\">" +
    t("Mock relay", "模拟继电器") +
    "</small></div><button id=\"cycle\" data-l-0=\"断电 1 秒后恢复\" disabled>" +
    t("Cycle for 1 s", "断电 1 秒后恢复") +
    "</button><button id=\"toggle\" data-l-aria-label=\"电源输出\" role=\"switch\" aria-checked=\"false\" aria-describedby=\"relay-state relay-kind\" aria-label=\"" +
    t("Power output", "电源输出") +
    "\" disabled></button></div>" +
    "<dialog id=\"unlock\" aria-labelledby=\"pin-title\"><form id=\"pin-form\"><h2 id=\"pin-title\"></h2><p id=\"pin-hint\"></p><div id=\"pin\" dir=\"ltr\">" +
    digits +
    "</div>" +
    "<div id=\"access\" role=\"alert\"></div><div class=\"pin-actions\"><button type=\"button\" id=\"cancel-pin\" data-l-0=\"取消\">" +
    t("Cancel", "取消") +
    "</button></div></form></dialog><small id=\"power-note\" role=\"status\"></small>"

  let meter =
    #|<div id="meter" hidden><dl>
    #|<dt data-l-0="实时功率">Active power</dt><dd id="mw">—</dd>
    #|<dt data-l-0="线路电压">Line voltage</dt><dd id="mv">—</dd>
    #|<dt data-l-0="电流">Current</dt><dd id="ma">—</dd>
    #|<dt data-l-0="本次启动用电量（估算）">Energy since boot (est.)</dt><dd id="mwh">—</dd>
    #|</dl><div class="meter-axis"><select id="metric" aria-label="Chart metric" data-l-aria-label="图表指标">
    #|<option data-l-0="功率">Power</option><option data-l-0="电压">Voltage</option><option data-l-0="电流">Current</option></select>
    #|<span id="range">—</span></div>
    #|<svg viewBox="0 0 1000 200" preserveAspectRatio="none" aria-hidden="true">
    #|<path d="M0 100H1000" stroke="currentColor" opacity=".18" vector-effect="non-scaling-stroke"/>
    #|<path id="meter-fill" fill="currentColor" opacity=".09"/>
    #|<path id="meter-line" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" vector-effect="non-scaling-stroke"/></svg>
    #|<div class="meter-axis"><span>−60 s</span><span data-l-0="现在">Now</span></div></div>
  @browser.by_id("resources").toggle_attr("open", true)
  ignore(
    @js.any(@browser.by_id("power-panel"))._call("insertAdjacentHTML", [
      @js.any("beforeend"),
      @js.any(relay + meter),
    ]),
  )
  let picker = @browser.by_id("metric")
  picker.listen("change", _ => {
    let i : Int32 = @js.any(picker)["selectedIndex"].cast()
    metric.val = i
    draw_meter()
  })
  |> ignore
}

///|
fn next_relay(
  view : (Int32, Int32, Int32),
  state : Int32,
  ack : Bool,
) -> (Int32, Int32, Int32) {
  let (previous, _, pending) = view
  let busy = if ack { 0 } else { pending }
  match state {
    0 | 1 => (state, 1, busy)
    _ => (previous, 0, busy)
  }
}

///|
fn relay_request(view : (Int32, Int32, Int32), cycle : Bool) -> Int32? {
  guard view is (state, 1, 0) else { return None }
  Some(if cycle { 2 } else { 1 - state })
}

///|
fn observe_relay(state : Int32, ack : Bool) -> Unit {
  let (s, c, b) = next_relay(current.val, state, ack)
  paint_relay(s, c, b)
}

///|
fn command_relay(cycle : Bool, post : (Int32) -> Unit) -> Unit {
  guard relay_request(current.val, cycle) is Some(op) else { return }
  let (state, _, _) = current.val
  paint_relay(state, 1, 1)
  post(op)
}

///|
fn relay_state(data : Json) -> Int32 {
  match data {
    { "on": 0, .. } => 0
    { "on": 1, .. } => 1
    _ => -1
  }
}

///|
fn power_post(
  path : String,
  key : String,
  done : (Int32, String) -> Unit,
) -> Unit {
  let req = @browser.request("POST", path)
  if !key.is_empty() {
    req.header("X-OpenLepus-Power", key)
  }
  req.send("", 4000, 256, (r, body, ok) => {
    done(if ok { r.status() } else { 0 }, body)
  })
  |> ignore
}

///|
fn bind_relay() -> Unit {
  let mut revision = 0
  let mut token = ""
  fn guarded() {
    @browser.by_id("cycle").has_attr("hidden")
  }
  let prompt = bind_pin()
  letrec authorized = (key : String) => {
    token = key
    command_relay(false, post)
  }
  and post = (op : Int32) => {
    revision += 1
    fn failed() {
      @browser.set_text(
        "power-note",
        t(
          "Check output before retrying", "操作未确认，请先核对输出",
        ),
      )
      observe_relay(-1, true)
    }
    power_post(["/off", "/on", "/cycle"][op], token, (status, body) => {
      if status == 403 && guarded() && op < 2 {
        token = ""
        get_json("/state", 4000, data => {
          let state = relay_state(data)
          guard state >= 0 else { return failed() }
          revision += 1
          observe_relay(state, true)
          if state != op {
            prompt(authorized)
          }
        })
        return
      }
      guard status == 200 else { return failed() }
      let state = relay_state(decode_response(body))
      guard state >= 0 else { return failed() }
      @browser.set_text("power-note", "")
      revision += 1
      observe_relay(state, true)
    })
  }
  @browser.on_window("pagehide", _ => token = "") |> ignore
  @browser.by_id("toggle").listen("click", _ => {
    if guarded() && token.is_empty() {
      prompt(authorized)
    } else {
      command_relay(false, post)
    }
  })
  |> ignore
  @browser.by_id("cycle").listen("click", _ => command_relay(true, post))
  |> ignore

  // The device has one event stream. Other tabs use one read at a time.
  fn read() {
    let start = revision
    get_json("/state", 3000, data => {
      if start == revision {
        observe_relay(relay_state(data), false)
      }
      @browser.timer(1500, read) |> ignore
    })
  }
  let stream = @browser.Scope::new()
  stream.keep(
    @browser.events(
      "/events",
      body => {
        revision += 1
        observe_relay(relay_state(decode_response(body)), false)
      },
      () => {
        stream.clear()
        observe_relay(-1, false)
        read()
      },
    ),
  )
}
