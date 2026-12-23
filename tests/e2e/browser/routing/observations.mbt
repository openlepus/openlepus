///|
fn number(value : @js.Any) -> Int64 raise {
  @string.parse_int64(value.to_string())
}

///|
async fn observe(
  feed : @js.Any,
  timeout : Int32,
  predicate : (@js.Any) -> Bool raise,
) -> @js.Any {
  let mut error = None
  let accept = @js.from_fn1(fn(event : @js.Any) {
    predicate(@js.json_parse(event["payload"].to_string())) catch {
      e => {
        error = Some(e)
        true
      }
    }
  })
  let result = wait(
    feed._call("waitForFrame", [
      @js.from_entries([("timeout", @js.any(timeout)), ("predicate", accept)]),
    ]),
  )
  if error is Some(err) {
    raise err
  }
  @js.json_parse(result["payload"].to_string())
}

///|
async fn Lab::subscription(
  self : Lab,
  page : @pw.Page,
  history~ : Bool = false,
) -> @js.Any {
  wait(
    self.api._call("subscriptionOnReload", [
      @js.any(page),
      @js.from_entries([("history", @js.any(history))]),
    ]),
  )
}

///|
/// Observe a single subscription for longer than the stale threshold, on
/// the device clock. A replacement stream cannot satisfy this assertion.
async fn Lab::sustained(
  self : Lab,
  page : @pw.Page,
  apply? : @pw.Locator,
  history~ : Bool = false,
) -> @js.Any {
  let stream = self.subscription(page, history~)
  let before = stream["data"]["network.status"]
  assert_eq(json(before["controller"]), "Current")
  let syncing = !@js.is_undefined(before["storage"]) &&
    before["storage"]["wired"].to_string() == "sync_pending"
  let mut start = None
  let mut now = number(stream["data"]["system.uptime"])
  let mut network = before
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      ignore(
        observe(stream["feed"], 25000, frame => {
          assert_false(frame["type"].to_string() == "unavailable")
          let data = frame["data"]
          if !@js.is_undefined(data) {
            if !@js.is_undefined(data["network.status"]) {
              network = data["network.status"]
            }
            if !@js.is_undefined(data["system.uptime"]) {
              now = number(data["system.uptime"])
            }
          }
          assert_eq(json(network["controller"]), "Current")
          assert_eq(json(network["settings"]), json(before["settings"]))
          if syncing {
            assert_eq(json(network["storage"]["wired"]), "sync_pending")
            assert_eq(json(network["deadline"]), json(before["deadline"]))
          }
          if apply is Some(_) {
            if @js.is_undefined(network["wireless_request"]) ||
              network["wireless_request"].to_string() != "Apply" {
              return false
            }
            assert_eq(json(network["wireless"]["stations"]), [])
            assert_eq(
              json(network["evidence"]["radio"]["stations_known"]),
              false,
            )
          }
          if start is None {
            start = Some(now)
          }
          now - start.unwrap() >= 11L
        }),
      )
    })
    if apply is Some(button) {
      button.click()
    }
  })
  assert_eq(page.locator("#apply").is_enabled(), !syncing)
  before
}

///|
async fn Lab::origin_outage(
  self : Lab,
  page : @pw.Page,
  en : @pw.Page,
  upstream : @js.Any,
  client : @js.Any,
) -> Unit {
  send(upstream, "pause-origin")
  expect(upstream, "^init: pause-origin pid=")
  expect(client, "^probe failed$")
  let stream = self.subscription(en)
  let start = number(stream["data"]["network.status"]["evidence"]["sampled_at"])
  let frame = observe(stream["feed"], 15000, frame => {
    let data = frame["data"]
    if @js.is_undefined(data) || @js.is_undefined(data["network.status"]) {
      return false
    }
    let ping = data["network.status"]["evidence"]["gateway_ping"]
    !@js.is_undefined(ping) && number(ping["at"]) > start
  })
  let network = frame["data"]["network.status"]
  let evidence = network["evidence"]
  let ping = evidence["gateway_ping"]
  assert_eq(json(network["controller"]), "Current")
  assert_eq(json(ping["target"]), json(network["settings"]["gateway"]))
  let age = number(evidence["sampled_at"]) - number(ping["at"])
  assert_true(age >= 0L && age < 6L)
  assert_eq(json(ping["result"]), "Reply")
  assert_eq(json(evidence["internet"]), "Unverified")
  assert_eq(json(evidence["radio"]["source"]), "AccessPoint")
  assert_eq(json(evidence["radio"]["state"]), "Ready")
  fresh(evidence)
  assert_eq(json(evidence["radio"]["stations_known"]), true)
  let stations = network["wireless"]["stations"]
  assert_eq(json(stations["length"]), 1)
  assert_eq(json(network["leases"]["length"]), 1)
  let lease = network["leases"]["0"]
  assert_true(number(lease["expires"]) > number(evidence["wired_dhcp_epoch"]))
  for
    (view, label) in [
      (page, "公网连通性未验证"),
      (en, "Internet access unverified"),
    ] {
    view.locator("#wan-link[data-state=up]").wait_for()
    assert_eq(
      view.locator("#gateway-target").text_content(),
      Some(ping["target"].to_string()),
    )
    assert_eq(view.locator("#internet").text_content(), Some(label))
    for id in ["gateway-when", "wifi-when", "lease-when"] {
      assert_eq(
        view.locator("#" + id).get_attribute("data-state"),
        Some("fresh"),
      )
    }
    assert_eq(
      view.locator("#wifi-state").get_attribute("data-state"),
      Some("up"),
    )
    assert_true(
      view
      .locator("#wifi-clients")
      .inner_text()
      .contains(stations["0"].to_string()),
    )
    assert_eq(view.locator("#lease-count").text_content(), Some("1"))
    assert_true(
      view.locator("#leases").inner_text().contains(lease["mac"].to_string()),
    )
    assert_true(view.locator("#apply").is_enabled())
  }
  expect(client, "^probe failed$")
  send(upstream, "resume-origin")
  expect(upstream, "^init: resume-origin pid=")
  expect(client, "^probe source=192[.]0[.]2[.]2$")
}

///|
async fn read_only(page : @pw.Page, lang : String) -> Unit {
  let label = if lang == "en" {
    "Network controller not responding"
  } else {
    "网络控制器未响应"
  }
  page.locator("#controller[data-state=stale]", has_text=label).wait_for()
  assert_eq(page.locator("#status").get_attribute("data-state"), Some("fresh"))
  assert_true(page.locator("#live").is_visible())
  for id in ["apply", "confirm", "wifi-apply", "wifi-confirm"] {
    assert_true(page.locator("#" + id).is_disabled())
  }
  for id in ["wan-link", "wifi-state"] {
    assert_eq(
      page.locator("#" + id).get_attribute("data-state"),
      Some("unknown"),
    )
  }
}

///|
async fn Lab::reject(
  self : Lab,
  page : @pw.Page,
  path : String,
  body : @js.Any,
  lang : String,
) -> Unit {
  self.localized(
    page,
    path,
    body,
    503,
    "controller_unavailable",
    lang,
    if lang == "en" {
      "Network controller unavailable. Try again when it responds."
    } else {
      "网络控制器暂不可用，请在恢复后重试。"
    },
  )
}

///|
fn changed(fields : @js.Any, changes : Json) -> @js.Any {
  @js.global_this()["Object"]._call("assign", [
    @js.new_object(),
    fields,
    @js.json_parse(changes.stringify()),
  ])
}

///|
async fn Lab::stalled(
  self : Lab,
  page : @pw.Page,
  en : @pw.Page,
  router : @js.Any,
  client : @js.Any,
) -> Unit {
  let draft = page.locator("#set-first").input_value()
  let before = self.sustained(en)
  send(router, "pause-owner")
  expect(router, "^init: pause-owner pid=")
  for view in [page, en] {
    for id in ["gateway-when", "wifi-when"] {
      view.locator("#" + id + "[data-state=expired]").wait_for()
    }
    assert_eq(
      view.locator("#controller").get_attribute("data-state"),
      Some("current"),
    )
    for id in ["wan-link", "wifi-state"] {
      assert_eq(
        view.locator("#" + id).get_attribute("data-state"),
        Some("unknown"),
      )
    }
    assert_true(view.locator("#apply").is_enabled())
  }
  read_only(page, "zh-CN")
  read_only(en, "en")
  expect(client, "^probe source=192[.]0[.]2[.]2$")
  let updated = page.locator("#updated").text_content()
  @async.with_timeout(30000, () => {
    while page.locator("#updated").text_content() == updated {
      @async.sleep(50)
    }
  })
  let stale = self.reload(en)
  assert_eq(json(stale["controller"]), "Stale")
  assert_eq(json(stale["online"]), false)
  assert_eq(json(stale["evidence"]["radio"]["stations_known"]), false)
  assert_eq(json(stale["wireless"]["stations"]), [])
  assert_true(
    number(stale["evidence"]["sampled_at"]) -
    number(stale["evidence"]["gateway_ping"]["at"]) >=
    6L,
  )
  assert_eq(json(stale["settings"]), json(before["settings"]))
  read_only(en, "en")
  self.reject(
    page,
    "config",
    changed(before["settings"], { "first": "10.42.0.120" }),
    "zh-CN",
  )
  self.reject(
    en,
    "wireless",
    changed(@js.new_object(), {
      "ssid": "Not queued",
      "enabled": true,
      "password": "",
    }),
    "en",
  )
  send(router, "restart")
  expect(router, "status=143")
  expect(router, "init: started pid=")
  read_only(page, "zh-CN")
  read_only(en, "en")
  let restarted = self.reload(en)
  assert_eq(json(restarted["controller"]), "Stale")
  for key in ["gateway_ping", "radio"] {
    assert_eq(json(restarted["evidence"][key]), json(stale["evidence"][key]))
  }
  assert_eq(json(restarted["online"]), false)
  assert_eq(page.locator("#set-first").input_value(), draft)
  send(router, "resume-owner")
  expect(router, "^init: resume-owner pid=")
  page.locator("#apply:enabled").wait_for(state=Attached)
  en.locator("#wifi-apply:enabled").wait_for(state=Attached)
  let after = self.reload(en)
  assert_eq(json(after["controller"]), "Current")
  assert_eq(json(after["settings"]), json(before["settings"]))
  assert_eq(json(after["wireless"]["ssid"]), json(before["wireless"]["ssid"]))
  for key in ["wired_request", "wireless_request"] {
    assert_true(@js.is_undefined(after[key]))
  }
  assert_eq(page.locator("#set-first").input_value(), draft)
}
