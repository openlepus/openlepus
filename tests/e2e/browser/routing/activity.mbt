///|
struct Activity {
  mut network : @js.Any
  mut history : @js.Any
  mut frames : Int32
  mut largest : Int32
  mut used : Int64
  mut peak : Int64
  mut watches : Int32
  posts : Array[String]
  mut error : Error?
}

///|
fn uuid(value : String) -> Unit raise {
  assert_eq(value.split("-").map(s => s.length()).to_array(), [8, 4, 4, 4, 12])
  for c in value {
    assert_true(c is ('0'..<='9' | 'a'..<='f' | '-'))
  }
}

///|
fn Activity::record(
  self : Activity,
  frame : @js.Any,
  text : String,
) -> Unit raise {
  let data = frame["data"]
  if frame["type"].to_string() == "history" {
    self.frames += 1
    self.largest = Int32::max(self.largest, @utf8.encode(text).length())
  }
  if @js.is_undefined(data) || @js.is_null(data) {
    return
  }
  if !@js.is_undefined(data["network.status"]) {
    self.network = data["network.status"]
  }
  let ram = data["system.memory"]
  if !@js.is_undefined(ram) && !@js.is_null(ram) {
    self.used = (number(ram["total_bytes"]) - number(ram["available_bytes"])) /
      1024L
    if self.used > self.peak {
      self.peak = self.used
    }
  }
  if frame["type"].to_string() != "history" {
    return
  }
  assert_true(@js.is_undefined(frame["revision"]))
  for
    term in [
      "history-private", "short!", "openlepus-client", "10.42.", "52:54:", "origin.test",
      "/run/", "password", "ssid", "trial_id",
    ] {
    guard !text.contains(term) else { fail("private value in history") }
  }
  let sources : FixedArray[@js.Any] = @js.global_this()["Object"]
    ._call("values", [data])
    .cast()
  for source in sources {
    if @js.is_null(source) {
      continue
    }
    assert_true(@utf8.encode(@js.json_stringify(source)).length() <= 12288)
    uuid(source["boot"].to_string())
    uuid(source["generation"].to_string())
    let entries : FixedArray[@js.Any] = source["entries"].cast()
    assert_true(entries.length() <= 32)
    for i, row in entries {
      assert_eq(
        number(row["seq"]),
        number(source["evicted"]) + i.to_int64() + 1L,
      )
      assert_true(
        number(row["count"]) > 0L && number(row["first"]) <= number(row["last"]),
      )
      if !@js.is_undefined(row["operation"]) && !@js.is_null(row["operation"]) {
        uuid(row["operation"].to_string())
      }
    }
  }
  self.history = data
}

///|
fn Activity::check(self : Activity) -> Unit raise {
  if self.error is Some(e) {
    raise e
  }
}

///|
async fn dashboard_activity(lab : Lab, english : Bool) -> (@pw.Page, Activity) {
  let trace : Activity = {
    network: @js.undefined(),
    history: @js.undefined(),
    frames: 0,
    largest: 0,
    used: 0L,
    peak: 0L,
    watches: 0,
    posts: [],
    error: None,
  }
  let page = lab.admin(english~, radio=true, activity=trace)
  page.locator("#diagnostics summary").click()
  @async.with_timeout(15000, () => {
    while @js.is_undefined(trace.history) ||
          @js.is_undefined(trace.history["manager"]) ||
          @js.is_undefined(trace.history["network"]) {
      trace.check()
      @async.sleep(25)
    }
  })
  trace.check()
  (page, trace)
}

///|
fn steps(source : @js.Any, id : String) -> Array[String] {
  let rows : FixedArray[@js.Any] = source["entries"].cast()
  rows
  .iter()
  .filter(row => row["operation"].to_string() == id)
  .map(row => row["kind"].to_string())
  .to_array()
}

///|
async fn operation(page : @pw.Page, button : String, path : String) -> String {
  let response = post(
    page,
    page.locator("#" + button + ":enabled"),
    "/api/v1/" + path,
  )
  let id = response.headers().get("x-openlepus-operation").unwrap()
  uuid(id)
  id
}

///|
async fn activity(lab : Lab) -> Unit {
  let (page, zh) = dashboard_activity(lab, false)
  let (view, en) = dashboard_activity(lab, true)
  fn repairs(trace : Activity) -> Int64 raise {
    let health : FixedArray[@js.Any] = trace.network["health"].cast()
    for row in health {
      if row["service"].to_string() == "LanDhcpDns" {
        return number(row["repairs"])
      }
    }
    fail("missing LAN service")
  }
  let initial = repairs(zh)
  async fn shown(p : @pw.Page, text : String) {
    p.locator("#activity-rows li", has_text=text).first().wait_for()
  }
  async fn progress(text : String) {
    page.locator("#wired-steps", has_text=text).wait_for()
  }
  async fn fault(name : String) {
    send("router", "store-" + name)
    expect("router", "^init: store-" + name + "$")
  }
  async fn trial(last : String) {
    page.locator("#set-last").fill(last)
    let id = operation(page, "apply", "config")
    act("pending")
    page.locator("#confirm:enabled").wait_for()
    progress("试用已生效")
    id
  }
  // Memory now starts expanded. Reopen it to request a fresh snapshot
  // before checking that history delivery goes idle.
  page.locator("#resources summary").click()
  page.locator("#resources:not([open])").wait_for(state=Attached)
  let frames = zh.frames
  page.locator("#resources summary").click()
  page.locator("#total[data-bytes]").wait_for()
  @async.with_timeout(15000, () => {
    while zh.frames == frames {
      zh.check()
      @async.sleep(25)
    }
  })
  page.locator("#wired-toggle").click()
  view.locator("#wifi-toggle").click()
  let draft = view.locator("#wifi-ssid")
  draft.fill("Unsubmitted")
  let idle = (zh.frames, en.frames)
  @async.sleep(5500)
  assert_eq((zh.frames, en.frames), idle)
  let used = zh.used
  assert_true(used > 0L)
  fault("write")
  fn now() -> Double {
    @js.global_this()["performance"]._call("now", []).cast()
  }
  let start = now()
  let activation = trial("10.42.0.160")
  let elapsed = now() - start
  let failed = operation(page, "confirm", "confirm")
  page.locator("#storage[data-wired=write_failed]").wait_for()
  progress("保存失败")
  shown(view, "Save failed")
  view.locator("#wired-steps", has_text="Device activity").wait_for()
  assert_false(
    page.locator("#wired-steps").inner_text().contains("设备操作"),
  )
  fault("sync")
  let retry = operation(page, "confirm", "confirm")
  page.locator("#storage[data-wired=sync_pending]").wait_for()
  progress("尚未核实是否已写入存储")
  shown(view, "Storage write unverified")
  assert_true(page.locator("#confirm").is_disabled())
  assert_false(steps(zh.history["network"], retry).contains("Confirmed"))
  fault("clear")
  act("committed")
  progress("已确认并保存")
  shown(view, "Confirmed and saved")
  assert_true(activation != failed && failed != retry && activation != retry)
  for trace in [zh, en] {
    trace.check()
    for id in [activation, failed, retry] {
      assert_eq(steps(trace.history["manager"], id), ["Checking", "Accepted"])
    }
    let net = trace.history["network"]
    assert_eq(steps(net, activation), ["Applying", "TrialActive"])
    assert_eq(steps(net, failed), ["Saving", "SaveFailed"])
    assert_eq(steps(net, retry), ["Saving", "DurabilityUnknown", "Confirmed"])
  }
  assert_true(view.locator("#wifi-ssid:focus").is_visible())
  assert_eq(draft.input_value(), "Unsubmitted")
  assert_true(en.posts.is_empty())
  assert_eq(zh.posts, ["/api/v1/config", "/api/v1/confirm", "/api/v1/confirm"])

  let offset = view.call_probe("activityScroll", args=[true])
  guard offset is Number(value, ..) && value > 0.0 else {
    fail("activity list did not scroll")
  }
  let invalid = @js.json_parse(
    "{\"enabled\":true,\"ssid\":\"history-private\",\"password\":\"short!\"}",
  )
  for _ in 0..<17 {
    assert_true(request(page, "wireless", invalid) is [422, ..])
  }
  view.locator("#activity-status", has_text="expired or are missing").wait_for()
  page.locator("#activity-status", has_text="移出或缺失").wait_for()
  assert_true(number(en.history["manager"]["evicted"]) > 0L)
  assert_eq(view.call_probe("activityScroll", args=[false]), offset)
  view.locator("#activity-more").click()
  shown(view, "Request rejected")
  assert_eq(view.call_probe("activityScroll", args=[false]), 0)
  let largest = Int32::max(zh.largest, en.largest)
  assert_true(largest > 0 && largest <= 24832)
  println(
    "Largest history frame \{largest} bytes, idle \{used} KiB, peak \{zh.peak} KiB, trial to visible step \{elapsed} ms",
  )
  let previous = zh.history
  let abandoned = trial("10.42.0.170")
  page.close()
  view.close()
  zh.check()
  en.check()
  act("repair")
  send("router", "restart")
  expect("router", "^init: started pid=")
  expect("router", "^OpenLepus OS ")
  let (reader, trace) = dashboard_activity(lab, true)
  for
    label in [
      "Previous settings restored", "Service not running as expected", "Attempting repair",
      "Recovery verified",
    ] {
    shown(reader, label)
  }
  let (localized, other) = dashboard_activity(lab, false)
  for
    label in [
      "已恢复之前的设置", "未按预期运行", "正在尝试修复", "已核实恢复",
    ] {
    shown(localized, label)
  }
  localized.close()
  other.check()
  let network = trace.history["network"]
  assert_eq(
    json(network["generation"]),
    json(previous["network"]["generation"]),
  )
  assert_not_eq(
    json(trace.history["manager"]["generation"]),
    json(previous["manager"]["generation"]),
  )
  assert_eq(json(network["boot"]), json(previous["network"]["boot"]))
  assert_eq(steps(network, abandoned), [
    "Applying", "TrialActive", "RollingBack", "RolledBack",
  ])
  let events : FixedArray[@js.Any] = network["entries"].cast()
  let repairs_log = events
    .iter()
    .filter(e => {
      !@js.is_undefined(e["subject"]) &&
      @js.json_stringify(e["subject"]) == "[\"Service\",\"LanDhcpDns\"]"
    })
    .map(e => e["kind"].to_string())
    .to_array()
  assert_eq(repairs_log, ["Missing", "Repairing", "Recovered"])
  assert_eq(json(trace.network["deadline"]), 0)
  assert_eq(json(trace.network["settings"]["last"]), "10.42.0.160")
  assert_eq(repairs(trace), initial + 1L)
  @runner.check_width(reader)
  send("router", "pause-owner")
  reader.locator("#controller[data-state=stale]").wait_for()
  send("router", "restart")
  reader.locator("#status[data-state=stale]").wait_for()
  reader.locator("#status[data-state=fresh]").wait_for()
  reader.locator("#activity-status", has_text="New activity session").wait_for()
  shown(reader, "Recovery verified")
  assert_eq(
    reader.locator("#activity-rows li", has_text="Recovery verified").count(),
    1,
  )
  assert_eq(
    json(trace.history["network"]["generation"]),
    json(network["generation"]),
  )
  assert_true(trace.watches >= 2)
  assert_eq(
    reader.locator("#controller").get_attribute("data-state"),
    Some("stale"),
  )
  assert_true(reader.locator("#apply").is_disabled())
  assert_true(trace.posts.is_empty())
  send("router", "resume-owner")
  reader.locator("#controller[data-state=current]").wait_for(state=Attached)
  reader.locator("#apply:enabled").wait_for(state=Attached)
  trace.check()
}
