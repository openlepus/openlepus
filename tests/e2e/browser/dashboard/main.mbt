///|
fn main {
  @runner.browser_test(
    "Linux dashboard subscribes, survives outages and reloads offline",
    timeout=60000,
    recovery,
  )
  @runner.browser_test(
    "observation batches isolate readers and reject invalid selections", readers,
  )
  @runner.browser_test(
    "language selection survives reload and reconnection without affecting another browser",
    timeout=60000,
    languages,
  )
  @runner.browser_test(
    "HTTP/1.1 observation batches yield connections and recover across eight same-origin tabs",
    timeout=60000,
    tabs,
  )
  @runner.service_test(
    "HTTP replies keep stable codes and localize only the text", localized_errors,
  )
}

///|
async fn localized_errors(context : @runner.Case) -> Unit {
  let manager = context.start_manager()
  defer manager.stop()
  let client = @pw.driver().request().new_context(timeout=3000)
  defer @async.protect_from_cancel(() => client.dispose())
  for
    (verb, status, code, en, zh) in [
      (
        "GET", 404, "not_found", "Resource not found.", "找不到请求的资源",
      ),
      ("POST", 405, "method", "Method not allowed.", "请求方法不受支持"),
    ] {
    for (lang, text) in [("en", en), ("zh-CN", zh)] {
      let response = client.fetch(manager.url() + "missing", http_method=verb, headers={
        "Accept-Language": lang,
      })
      let headers = response.headers()
      assert_eq(response.status(), status)
      assert_eq(headers.get("content-language"), Some(lang))
      assert_eq(headers.get("x-openlepus-code"), Some(code))
      assert_eq(@json.parse(headers["x-openlepus-params"]), Json::object({}))
      assert_eq(response.text(), text)
    }
  }
}

///|
async fn install(page : @pw.Page) -> Unit {
  let script = @pw.PageAddInitScriptArgScriptRecord::new(
    path="tests/e2e/browser/_build/js/debug/build/dashboard/probe/probe.js",
  )
  ignore(page.add_init_script_full(Record(script)))
}

///|
async fn readers(context : @runner.Case, browser : @pw.Browser) -> Unit {
  let manager = context.start_manager()
  defer manager.stop()
  let page = browser.new_page()
  install(page)
  ignore(page.goto(manager.url() + "style.css#readers"))
  async fn check(name : String, topic : String) -> Unit {
    let batch = page.evaluate(name)
    assert_eq(batch, {
      "mime": "text/event-stream",
      "type": "snapshot",
      "revision": "1",
      "keys": [Json::string(topic)],
      "ended": true,
    })
  }
  @async.with_task_group(group => {
    group.spawn_bg(() => check("hostBatch", "system.hostname"))
    check("uptimeBatch", "system.uptime")
  })
  assert_eq(page.evaluate("invalidBatch"), {
    "status": 400,
    "code": "invalid_selection",
  })
  check("uptimeBatch", "system.uptime")
  let client = @pw.driver().request().new_context(timeout=5000)
  defer @async.protect_from_cancel(() => client.dispose())
  for origin in [None, Some("http://localhost:1")] {
    let headers = { "Content-Type": "application/json" }
    if origin is Some(value) {
      headers["Origin"] = value
    }
    let response = client.post(
      manager.url() + "api/v1/events",
      headers~,
      data="{\"topics\":[\"system.hostname\"]}",
    )
    assert_eq(response.status(), 403)
  }
  manager.restart()
}

///|
async fn wait_state(page : @pw.Page, state : String, timeout? : Int32) -> Unit {
  page.locator("#status[data-state=\{state}]").wait_for(timeout?)
}

///|
async fn fresh(page : @pw.Page, lang : String) -> Unit {
  page.locator("html[lang=\{lang}] #status[data-state=fresh]").wait_for()
  assert_eq(
    page.locator("h1").text_content(),
    Some(if lang == "en" { "Overview" } else { "系统概览" }),
  )
  let prefix = if lang == "en" { "Updated " } else { "更新于 " }
  assert_true(page.locator("#updated").inner_text().has_prefix(prefix))
}

///|
async fn languages(context : @runner.Case, browser : @pw.Browser) -> Unit {
  let manager = context.start_manager()
  defer manager.stop()
  let url = manager.url()
  let client = @pw.driver().request().new_context(timeout=5000)
  defer @async.protect_from_cancel(() => client.dispose())
  for (preference, expected) in [("fr-FR", "zh-CN"), ("zh;q=0.1,en-GB", "en")] {
    let r = client.get(url, headers={ "Accept-Language": preference })
    assert_eq(r.headers().get("content-language"), Some(expected))
    assert_true(
      r.headers()["vary"].to_lower().contains("cookie, accept-language"),
    )
    let html = r.text()
    assert_true(html.contains("lang=\"\{expected}\""))
    assert_true(
      html.contains(
        if expected == "en" {
          "Dashboard help"
        } else {
          "看板说明"
        },
      ),
    )
  }
  let en = browser.new_page(locale="en-US")
  let zh = browser.new_page(locale="zh-CN")
  let mut writes = 0
  for page in [en, zh] {
    page.set_default_timeout(10000)
    install(page)
    ignore(
      page.on_request(req => {
        if !req.url().has_prefix(url) ||
          (req.http_method() != "GET" && req.url() != url + "api/v1/events") {
          writes += 1
        }
      }),
    )
    ignore(page.goto(url))
  }
  fresh(en, "en")
  fresh(zh, "zh-CN")
  assert_true(
    en.locator("#hostname").text_content() ==
    zh.locator("#hostname").text_content(),
  )
  en.get_by_role(Button, name="Dashboard help").click()
  en.get_by_role(Button, name="Close", exact=true).click()
  for width in [1280, 390, 320] {
    en.set_viewport_size(width~, height=844)
    assert_eq(en.evaluate("fitsWidth"), true)
    assert_true(en.locator("#language").is_visible())
  }
  for (page, lang, next) in [(en, "en", "zh-CN"), (zh, "zh-CN", "en")] {
    let button = page.locator("#language")
    let start = page.evaluate("pageOrigin")
    for scheme in ["light", "dark"] {
      page.emulate_media(
        color_scheme=if scheme == "light" { Light } else { Dark },
      )
      page.locator("html[data-theme=\{scheme}]").wait_for()
      for width in [320, 390, 800, 1280] {
        page.set_viewport_size(width~, height=844)
        button.press("Enter")
        fresh(page, next)
        assert_eq(page.locator("#language:focus").count(), 1)
        assert_eq(page.evaluate("fitsWidth"), true)
        button.press("Enter")
        fresh(page, lang)
      }
    }
    button.click()
    fresh(page, next)
    assert_eq(page.evaluate("pageOrigin"), start)
  }
  @async.with_task_group(group => {
    group.spawn_bg(() => ignore(en.reload()))
    ignore(zh.reload())
  })
  fresh(en, "zh-CN")
  fresh(zh, "en")
  manager.stop()
  wait_state(zh, "stale")
  assert_true(zh.locator("#feedback").inner_text().contains("Retrying"))
  manager.restart()
  fresh(en, "zh-CN")
  fresh(zh, "en")
  assert_eq(writes, 0)
}

///|
async fn tabs(context : @runner.Case, browser : @pw.Browser) -> Unit {
  let manager = context.start_manager()
  defer manager.stop()
  let url = manager.url()
  let shared = browser.new_context(locale="en")
  let counts = Array::make(8, 0)
  let mut wrong_mime = false
  async fn open(i : Int32) -> @pw.Page {
    let page = shared.new_page()
    install(page)
    ignore(
      page.on_response(response => {
        if response.url() == url + "api/v1/events" && response.ok() {
          if response.headers().get("content-type") != Some("text/event-stream") {
            wrong_mime = true
          }
          counts[i] += 1
        }
      }),
    )
    ignore(page.goto(url + "#batches"))
    wait_state(page, "fresh", timeout=12000)
    page
  }
  let jobs : Array[async () -> @pw.Page] = Array::makei(8, i => () => open(i))
  let pages = @async.all(jobs[:])
  @async.with_timeout(5000, () => {
    while pages[0].evaluate("nextBatchStarted") is False {
      @async.sleep(30)
    }
  })
  @async.with_timeout(5000, () => {
    while pages[0].evaluate("nextSnapshot") is Null {
      @async.sleep(30)
    }
    assert_eq(pages[0].evaluate("nextSnapshot"), "1")
  })
  let first = counts.copy()
  assert_eq(pages[0].evaluate("systemStatus"), 200)
  @async.with_timeout(8000, () => {
    while counts.zip(first).any(pair => pair.1 == pair.0) {
      @async.sleep(100)
    }
  })
  manager.stop()
  @async.with_task_group(group => {
    for page in pages {
      group.spawn_bg(() => wait_state(page, "stale", timeout=9000))
    }
  })
  manager.restart()
  @async.with_task_group(group => {
    for page in pages {
      group.spawn_bg(() => wait_state(page, "fresh", timeout=12000))
    }
  })
  assert_false(wrong_mime)
}
