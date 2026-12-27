///|
async fn selections(page : @pw.Page) -> Int32 {
  guard page.evaluate("observationTrace")
    is { "peak": 1, "requests": Array(requests), .. } &&
    !requests.is_empty() else {
    fail("missing or overlapping observations")
  }
  for selection in requests {
    guard selection is Object(fields) &&
      fields.length() == 1 &&
      fields.get("topics") is Some(Array(topics)) &&
      topics.length() == 3 else {
      fail("unexpected observation selection")
    }
    for topic in ["system.hostname", "system.memory", "system.uptime"] {
      assert_true(topics.contains(Json::string(topic)))
    }
  }
  requests.length()
}

///|
fn uptime(sample : Json) -> UInt64 raise {
  guard sample is { "uptime": String(seconds), .. } else {
    fail("missing uptime")
  }
  @string.parse_uint64(seconds)
}

///|
/// Keep machine-specific values out of test failure output.
async fn check_sample(page : @pw.Page, sample : Json) -> Unit {
  let first = page.evaluate("dashboardReadings")
  guard sample
    is { "hostname": String(host), "memory_total_bytes": String(bytes), .. } &&
    first
    is {
      "name": String(name),
      "total": String(total),
      "available": String(available),
      ..
    } &&
    name == host &&
    total == bytes else {
    fail("browser values do not match the live API")
  }
  assert_true(
    !available.is_empty() && available.iter().all(c => c is ('0'..<='9')),
  )
  assert_true(@string.parse_uint64(available) <= @string.parse_uint64(total))
  guard page.locator("#total").inner_text().split(" ").to_array()
    is [amount, unit] else {
    fail("invalid memory label")
  }
  let scale = match unit {
    "B" => 1.0
    "KiB" => 1024.0
    "MiB" => 1048576.0
    "GiB" => 1073741824.0
    _ => fail("unknown memory unit")
  }
  assert_true(
    (@string.parse_double(total) / scale - @string.parse_double(amount)).abs() <=
    0.005001,
  )
  let count = selections(page)
  @async.with_timeout(8500, () => {
    while uptime(page.evaluate("dashboardReadings")) <= uptime(first) {
      @async.sleep(50)
    }
  })
  assert_true(selections(page) > count)
}

///|
async fn history_and_layout(page : @pw.Page) -> Unit {
  assert_eq(page.get_by_role(Button, name="刷新").count(), 0)
  assert_eq(page.locator("#feedback").text_content(), Some(""))
  let updated = page.locator("#updated").inner_text()
  guard updated.split("更新于 ").to_array() is [_, time] else {
    fail("missing localized timestamp")
  }
  let parts = time.split(":").to_array()
  assert_true(
    parts.length() == 3 &&
    parts.every(s => s.length() == 2 && s.iter().all(c => c is ('0'..<='9'))),
  )
  @async.with_timeout(8500, () => {
    while @string.parse_int(
            page.locator("#chart").get_attribute("data-points").unwrap_or("0"),
          ) <
          2 {
      @async.sleep(50)
    }
  })
  assert_true(
    page.locator("#line").get_attribute("d").unwrap_or("").contains("C"),
  )
  for range in [300, 900, 60] {
    let button = page.locator("#range\{range}")
    button.click()
    assert_eq(button.get_attribute("aria-pressed"), Some("true"))
  }
  page.locator("#plot").press("ArrowLeft")
  assert_true(page.locator("#sample-time").is_visible())
  let geometry =
    #|(() => {
    #|  const cursor = document.querySelector("#cursor");
    #|  const plot = document.querySelector("#plot");
    #|  const x = Number(cursor.dataset.x);
    #|  const y = Number(cursor.dataset.y);
    #|  return !plot.querySelector("[style]") && cursor.dataset.side === (x > 50 ? "left" : "right") &&
    #|    Math.abs(cursor.offsetLeft - plot.clientWidth * x / 100) <= 1 &&
    #|    Math.abs(parseFloat(getComputedStyle(cursor, "::before").top) - cursor.clientHeight * y / 100) <= 1;
    #|})()
  assert_eq(page.evaluate(geometry), true)
  page.locator("#plot").press("Escape")
  assert_false(page.locator("#sample-time").is_visible())
  assert_eq(page.evaluate("dashboardScheme"), "light")
  page.get_by_label("切换深色模式").click()
  assert_eq(page.evaluate("dashboardScheme"), "dark")
  assert_eq(
    page.locator("#theme-icon").get_attribute("href"),
    Some("/icons.svg#sun"),
  )
  assert_eq(page.locator("html").get_attribute("data-theme"), Some("dark"))
  page.get_by_role(Button, name="看板说明").click()
  page.get_by_role(Dialog).wait_for()
  page.keyboard().press("Escape")
  for width in [320, 390, 820, 1280] {
    page.set_viewport_size(width~, height=800)
    guard page.evaluate("dashboardLayout")
      is {
        "columns": Number(cols, ..),
        "left": Number(left, ..),
        "images": true,
        "icons": true,
        ..
      } else {
      fail("missing image or empty icon at \{width}")
    }
    if width <= 800 {
      assert_true(left <= 16)
    }
    assert_eq(cols, if width <= 800 { 1.0 } else { 2.0 })
    assert_eq(page.evaluate("fitsWidth"), true)
  }
  ignore(selections(page))
}

///|
async fn recovery(manager : @runner.Fixture, browser : @pw.Browser) -> Unit {
  let url = manager.url()
  let page = browser.new_page(locale="zh-CN", service_workers=Block)
  page.set_default_timeout(8500)
  let sample = page
    .request()
    .get(url + "api/v1/system", timeout=3000, fail_on_status_code=true)
    .json()
    .json()
  let mut navigations = 0
  let mut errors = 0
  let mut forbidden = 0
  ignore(page.on_page_error(_ => errors += 1))
  ignore(
    page.on_frame_navigated(frame => {
      if frame.parent_frame() is None {
        navigations += 1
      }
    }),
  )
  ignore(
    page.route(
      "**/*",
      route => {
        let target = route.request().url()
        if !target.has_prefix(url) ||
          target.split("?").to_array()[0] == url + "api/v1/system" {
          forbidden += 1
          route.abort()
        } else {
          route.continue_()
        }
      },
      on_error=_ => errors += 1,
    ),
  )
  @runner.install_dashboard_probe(page)
  ignore(page.goto(url + "#faults"))
  wait_state(page, "unavailable")
  let feedback = page.locator("#feedback")
  assert_true(feedback.inner_text().contains("不可用"))
  assert_true(
    page.locator("#total").get_attribute("data-bytes").unwrap_or("") == "",
  )
  for id in ["hostname", "uptime", "total", "available"] {
    assert_true(page.locator("#" + id).inner_text() == "—")
  }
  assert_true(page.locator("#copy").is_disabled())
  page.dispatch_event("html", "probe-live")
  wait_state(page, "fresh")
  page.locator("#copy").click()
  page.get_by_text("已复制主机名").wait_for()
  check_sample(page, sample)
  history_and_layout(page)
  page.dispatch_event("html", "probe-invalid")
  let valid = page.evaluate("dashboardReadings")
  wait_state(page, "stale", timeout=2500)
  assert_true(feedback.inner_text().contains("过期"))
  assert_true(page.evaluate("dashboardReadings") == valid)
  page.dispatch_event("html", "probe-live")
  wait_state(page, "fresh")
  page.dispatch_event("html", "probe-silent")
  let last = page.evaluate("dashboardReadings")
  wait_state(page, "stale")
  assert_eq(page.evaluate("silenceExpired"), true)
  assert_true(page.evaluate("dashboardReadings") == last)
  let attempts = selections(page)
  page.dispatch_event("html", "probe-live")
  wait_state(page, "fresh")
  assert_true(selections(page) > attempts)
  let prior = selections(page)
  let before = page.evaluate("dashboardReadings")
  manager.stop()
  wait_state(page, "stale", timeout=2500)
  assert_true(page.evaluate("dashboardReadings") == before)
  @async.sleep(1100)
  manager.restart()
  wait_state(page, "fresh")
  assert_true(selections(page) > prior)
  assert_true(uptime(page.evaluate("dashboardReadings")) > uptime(before))
  assert_eq(navigations, 1)
  ignore(page.reload())
  wait_state(page, "fresh")
  assert_eq(page.locator("html").get_attribute("data-theme"), Some("dark"))
  ignore(selections(page))
  assert_eq(forbidden, 0)
  assert_eq(errors, 0)
}
