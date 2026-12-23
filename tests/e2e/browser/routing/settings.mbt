///|
async fn Lab::settings(
  self : Lab,
  page : @pw.Page,
  router : @js.Any,
  client : @js.Any,
  en : @pw.Page,
) -> Unit {
  let before = self.reload(en)["settings"]
  let first = "10.42.0.1/24"
  let second = "172.22.9.1/23"
  // Client and router must share a /23 across two different /24s.
  let candidate = changed(before, {
    "wan": "192.0.2.3",
    "wan_prefix": 26,
    "lan": "172.22.9.1",
    "lan_prefix": 23,
    "first": "172.22.8.240",
    "last": "172.22.8.249",
    "resolver": "192.0.2.9",
  })
  async fn observed(ip : String) -> Unit {
    @async.with_timeout(30000, () => {
      while page.locator("#lan-ip").text_content() != Some(ip) ||
            page.locator("#status").get_attribute("data-state") != Some("fresh") {
        @async.sleep(50)
      }
    })
  }
  async fn change() -> Unit {
    for
      field in [
        "wan", "wan_prefix", "lan", "lan_prefix", "first", "last", "resolver",
      ] {
      page
      .locator("#set-" + field.replace_all(old="_", new="-"))
      .fill(candidate[field].to_string())
    }
    let response = post(page, page.locator("#apply"), "/config")
    assert_eq(response.headers().get("x-openlepus-code"), Some("switching"))
    assert_eq(
      @json.parse(response.headers().get("x-openlepus-params").unwrap_or("")),
      { "address": "172.22.9.1", "seconds": "30" },
    )
    expect(router, "settings pending")
    expect(
      client, "^lease=172[.]22[.]8[.]24[0-9] mask=255[.]255[.]254[.]0 gateway=172[.]22[.]9[.]1 dns=172[.]22[.]9[.]1$",
    )
    observed(second)
    assert_eq(page.locator("#wan-ip").text_content(), Some("192.0.2.3/26"))
  }
  observed(first)
  page.locator("#wired-toggle").click()
  page.locator("#set-http").uncheck()
  let plot = page.locator("#traffic-plot")
  page.locator("#traffic-pause:enabled").wait_for()
  plot.press("Home")
  let held = plot.get_attribute("aria-valuetext")
  assert_true(
    held is Some(label) &&
    label.split("下载").to_array() is [_, suffix, ..] &&
    suffix.contains("上传"),
  )
  change()
  expect(client, "192[.]0[.]2[.]1.*Connection refused")
  expect(router, "^station source=192[.]0[.]2[.]3$")
  let trial = self.reload(en)
  assert_eq(
    json(trial["settings"]),
    json(changed(candidate, { "allow_http": false })),
  )
  assert_true(
    number(trial["deadline"]) > 0L &&
    !@js.is_undefined(trial["trial_id"]) &&
    !@js.is_null(trial["trial_id"]) &&
    !trial["trial_id"].to_string().is_empty(),
  )
  en.locator("#result", has_text="Trial").wait_for()
  page.locator("#result", has_text="试用中").wait_for()
  let services = @js.array_from(trial["health"]).map(s => {
    s["service"].to_string()
  })
  services.sort()
  assert_eq(services, ["AccessPoint", "WirelessDhcpDns"])
  send(router, "pause-owner")
  expect(router, "^init: pause-owner pid=")
  read_only(page, "zh-CN")
  page.locator("#wired-review").wait_for()
  self.reject(page, "confirm", trial["deadline"], "zh-CN")
  let mut writes = 0
  let listeners = [page, en].map(view => {
    view.on_request(request => {
      if request.http_method() == "POST" &&
        !request.url().has_suffix("/api/v1/events") {
        writes += 1
      }
    })
  })
  send(router, "restart")
  page.locator("#status[data-state=stale]").wait_for()
  let starts : FixedArray[@js.Any] = [
    pattern("init: started pid="),
    pattern("^OpenLepus OS  manager ready$"),
  ]
  ignore(wait(router._call("expect", [@js.any(starts)])))
  let again = self.reload(en)
  assert_eq(json(again["controller"]), "Stale")
  for key in ["deadline", "trial_id"] {
    assert_eq(json(again[key]), json(trial[key]))
  }
  read_only(en, "en")
  en.locator("#wired-remaining:text-is(\"0 s\")").wait_for(timeout=45000)
  page.locator("#wired-remaining:text-is(\"0 秒\")").wait_for()
  assert_eq(
    page.locator("#traffic-pause").get_attribute("data-state"),
    Some("held"),
  )
  assert_eq(plot.get_attribute("aria-valuetext"), held)
  for view in [page, en] {
    assert_true(view.locator("#confirm").is_disabled())
  }
  en.locator("#language").click()
  assert_eq(en.locator("#wired-remaining").text_content(), Some("0 秒"))
  assert_true(en.locator("#confirm").is_disabled())
  let expired = self.reload(en)
  for key in ["deadline", "trial_id"] {
    assert_eq(json(expired[key]), json(trial[key]))
  }
  assert_eq(json(expired["controller"]), "Stale")
  en.locator("html[lang=zh-CN] #wired-review[data-state=pending]").wait_for()
  assert_eq(en.locator("#wired-remaining").text_content(), Some("0 秒"))
  assert_true(en.locator("#confirm").is_disabled())
  send(router, "resume-owner")
  expect(router, "settings restored")
  observed(first)
  expect(
    client, "^lease=10[.]42[.]0[.]1(?:[0-4][0-9]|50) mask=255[.]255[.]255[.]0 gateway=10[.]42[.]0[.]1 dns=10[.]42[.]0[.]1$",
  )
  for listener in listeners {
    listener.dispose()
  }
  assert_eq(writes, 0)
  assert_eq(json(self.reload(en)["settings"]), json(before))
  plot.press("Escape")
  page.locator("#traffic-when", has_text="现在").wait_for()
  assert_true(plot.get_attribute("aria-valuetext") != held)
  ignore(
    wait(client._call("live", [pattern("^probe source=192[.]0[.]2[.]2$")])),
  )
  change()
  expect(client, "^probe source=192[.]0[.]2[.]3$")
  let result = post(page, page.locator("#confirm"), "/api/v1/confirm")
  assert_eq(result.headers().get("x-openlepus-code"), Some("saving"))
  expect(router, "settings committed")
  page.locator("#confirm:disabled").wait_for(state=Attached)
  send(router, "reboot")
  page.locator("#status[data-state=stale]").wait_for()
  expect(router, "init: ready pid=1", timeout=240000)
  expect(router, "routing ready")
  page.locator("#status[data-state=fresh]").wait_for(timeout=60000)
  ignore(router._call("mark", [@js.any("dashboard")]))
  expect(router, "station DHCP ready")
  ignore(
    wait(client._call("live", [pattern("^probe source=192[.]0[.]2[.]3$")])),
  )
  let saved = self.reload(page)
  assert_eq(json(saved["settings"]), json(candidate))
  assert_eq(json(saved["deadline"]), 0)
  observed(second)
  for field in ["first", "resolver"] {
    assert_eq(
      page.locator("#set-" + field).input_value(),
      candidate[field].to_string(),
    )
  }
  assert_eq(page.locator("#wan-ip").text_content(), Some("192.0.2.3/26"))
}
