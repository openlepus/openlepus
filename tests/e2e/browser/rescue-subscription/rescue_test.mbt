///|
async fn expect_requests(self : @runner.Fixture, count : Int32) -> Unit {
  for i = 0; i < 100 && self.count("requests") < count; i = i + 1 {
    @async.sleep(10)
  }
  assert_eq(self.count("requests"), count, msg="expected a fresh event request")
}

///|
/// Observe the browser independently of the server counters and rendered UI.
priv struct Stream {
  id : String
  verb : String
  mut messages : Int32
}

///|
fn diagnostic(
  trace : Array[Stream],
  posts : Int32,
  errors : Array[String],
) -> String {
  let rows : Array[Json] = trace.map(s => {
    "id": Json::string(s.id),
    "method": Json::string(s.verb),
    "messages": Json::number(s.messages.to_double()),
  })
  let result : Json = {
    "trace": Json::array(rows),
    "posts": Json::number(posts.to_double()),
    "errors": Json::array(errors.map(Json::string)),
  }
  result.stringify()
}

///|
fn record(
  trace : Array[Stream],
  event : @playwright.CDPSessionEventEvent,
) -> Unit {
  guard event.params() is Some(params) else { return }
  match event.http_method() {
    "Network.requestWillBeSent" => {
      let request = params.get("request")
      if request.get("url").text().has_suffix("/events") {
        trace.push({
          id: params.get("requestId").text(),
          verb: request.get("method").text(),
          messages: 0,
        })
      }
    }
    "Network.eventSourceMessageReceived" => {
      let id = params.get("requestId").text()
      for stream in trace {
        if stream.id == id {
          stream.messages += 1
        }
      }
    }
    _ => ()
  }
}

///|
async fn freeze(page : @playwright.Page) -> Unit {
  page.clock().install(time=1767225600000L)
  page.clock().pause_at(1767225601000L)
}

///|
async fn reconnect(
  page : @playwright.Page,
  fixture : @runner.Fixture,
  url : String,
  lang : String,
) -> Unit {
  let message = match lang {
    "en" => "Reconnecting to the device…"
    "zh-CN" => "正在重新连接设备…"
    _ => fail("unknown Rescue language")
  }
  page.set_default_timeout(2000)
  let errors = []
  let listener = page.on_page_error(error => errors.push(error))
  defer listener.dispose()
  freeze(page)
  let session = page.context().new_cdp_session(Page(page))
  ignore(session.send("Network.enable"))
  let trace = []
  let network = session.on_event(event => record(trace, event))
  defer network.dispose()
  defer @async.protect_from_cancel(() => {
    println(diagnostic(trace, fixture.count("posts"), errors))
  })
  freeze(page)
  ignore(page.goto(url))
  let check = page.locator("#check")
  let idle = page.locator("#activity[data-state=idle]")
  let stale = page.locator("#activity[data-state=stale]")
  idle.wait_for(state=Attached)
  assert_true(check.is_enabled())
  fixture.act("disconnect")
  stale.wait_for(state=Attached)
  assert_eq(stale.text_content(), Some(message))
  assert_true(check.is_disabled())
  page.clock().run_for(1000L)
  expect_requests(fixture, 2)
  page.clock().run_for(3000L)
  assert_true(
    check.is_disabled(),
    msg="a silent connection cannot restore authority",
  )
  page.clock().run_for(1000L)
  expect_requests(fixture, 3)
  assert_eq(
    fixture.ask("retired"),
    "true",
    msg="retire the stalled connection before retrying",
  )
  idle.wait_for(state=Attached)
  assert_true(check.is_enabled())
  // After a snapshot the three-heartbeat deadline is exactly 15 seconds.
  page.clock().run_for(14999L)
  assert_true(check.is_enabled())
  page.clock().run_for(1L)
  stale.wait_for(state=Attached)
  assert_eq(stale.text_content(), Some(message))
  assert_true(check.is_disabled())
  assert_eq(trace.map(s => (s.verb, s.messages)), [
    ("GET", 1),
    ("GET", 0),
    ("GET", 1),
  ])
  assert_eq(errors, [])
}

///|
/// A live event stream can outlast a stalled Wasm body.
async fn transfer(
  page : @playwright.Page,
  fixture : @runner.Fixture,
  url : String,
) -> Unit {
  freeze(page)
  @async.with_task_group(group => {
    group.spawn_bg(() => ignore(page.goto(url)))
    ignore(page.wait_for_response("**/recovery.wasm"))
  })
  let mut failed = false
  let failure = page.on_request_failed(r => {
    if r.url().has_suffix("/recovery.wasm") {
      failed = true
    }
  })
  defer failure.dispose()
  @async.with_timeout(3000, () => {
    page.clock().run_for(10000L)
    while !failed {
      @async.sleep(10)
    }
  })
  page.clock().resume_clock()
  assert_eq(fixture.count("loads"), 1)
  let install = page.locator("#install")
  assert_true(install.is_disabled())
  fixture.act("checking")
  // Recovery registers addEventListener callbacks. Readiness is observed
  // through the completed module response and controls after the next event.
  @async.sleep(100)
  assert_eq(
    page.locator("#activity").get_attribute("data-state"),
    Some("checking"),
  )
  assert_true(install.is_disabled())
  fixture.act("idle")
  page.locator("#install:enabled").wait_for(timeout=3000)
  assert_eq(fixture.count("loads"), 2)
}

///|
async fn scenario(lang : String, stall : String) -> Unit {
  @runner.browser(
    (fixture, browser) => {
      if stall == "module" {
        transfer(browser.new_page(), fixture, fixture.url())
      } else {
        reconnect(
          browser.new_page(service_workers=Block),
          fixture,
          fixture.url(),
          lang,
        )
      }
      assert_eq(
        fixture.count("posts"),
        0,
        msg="recovery never submits a disk check or write",
      )
    },
    command="start/\{lang}/\{stall}",
  )
}

///|
async test "Rescue bounds the first snapshot after reconnect: headers en" {
  scenario("en", "headers")
}

///|
async test "Rescue bounds the first snapshot after reconnect: snapshot en" {
  scenario("en", "snapshot")
}

///|
async test "Rescue retires a stalled transfer module en" {
  scenario("en", "module")
}

///|
async test "Rescue bounds the first snapshot after reconnect: headers zh-CN" {
  scenario("zh-CN", "headers")
}

///|
async test "Rescue bounds the first snapshot after reconnect: snapshot zh-CN" {
  scenario("zh-CN", "snapshot")
}

///|
async test "Rescue retires a stalled transfer module zh-CN" {
  scenario("zh-CN", "module")
}

///|
async test "Wasm browser bindings deliver form events and release pending callbacks" {
  for lang in ["en", "zh-CN"] {
    @runner.browser(
      (fixture, browser) => {
        let page = browser.new_page()
        let errors = []
        let listener = page.on_page_error(error => errors.push(error))
        defer listener.dispose()
        ignore(page.goto(fixture.url()))
        let result = page.locator("#result")
        result.filter(has_text="ready").wait_for()
        page.locator("#submit").click()
        assert_eq(result.text_content(), Some("ready"))
        page.locator("#name").fill("OpenLepus 测试")
        assert_eq(result.text_content(), Some("OpenLepus 测试"))
        page.locator("#checkbox").check()
        assert_eq(result.text_content(), Some("true"))
        page.locator("#submit").click()
        assert_eq(result.text_content(), Some("submitted OpenLepus 测试"))
        page.locator("#arm").click()
        page.locator("#release").click()
        page.locator("#name").fill("retired")
        page.locator("#checkbox").uncheck()
        // This also exercises a queued timer and a Fetch completion after clear.
        page.clock().run_for(1000L)
        @async.sleep(600)
        assert_eq(result.text_content(), Some("released"))
        assert_eq(fixture.count("posts"), 0)
        assert_eq(errors, [])
      },
      command="start/\{lang}/upload",
    )
  }
}

///|
async test "Wasm upload reports real byte progress and sends the selected file" {
  for lang in ["en", "zh-CN"] {
    @runner.browser(
      (fixture, browser) => {
        let page = browser.new_page()
        ignore(page.goto(fixture.url()))
        page.locator("#result").filter(has_text="ready").wait_for()
        page.locator("#rebind").click()
        page.locator("#rebind").click()
        page
        .locator("#bundle")
        .set_input_files_full(
          Record(
            @playwright.LocatorSetInputFilesArgFilesRecord::new(
              name="fixture.bin",
              mime_type="application/octet-stream",
              buffer=Bytes::make(16777216, b'\x5a'),
            ),
          ),
        )
        page.locator("#filename").filter(has_text="fixture.bin").wait_for()
        page.locator("#install").click()
        page.locator("#busy").filter(has_text="true").wait_for()
        let progress = page.wait_for_function_full(
          String(
            "document.querySelector('#upload-progress').value > 0 && document.querySelector('#upload-progress').value < 1",
          ),
          polling=Float(10.0),
          timeout=10000,
        )
        progress.dispose()
        page
        .locator("#update-result")
        .filter(has_text="received")
        .wait_for(timeout=20000)
        assert_eq(fixture.count("uploaded"), 16777216)
        assert_eq(fixture.ask("valid-upload"), "true")
        assert_eq(fixture.count("posts"), 1)
        assert_eq(page.locator("#busy").text_content(), Some("false"))
        // A replacement binding must submit once. Suspension cancels an active
        // upload and drops both progress and completion callbacks.
        page.locator("#install").click()
        let partial = page.wait_for_function_full(
          String(
            "document.querySelector('#upload-progress').value > 0 && document.querySelector('#upload-progress').value < 1",
          ),
          polling=Float(10.0),
          timeout=10000,
        )
        partial.dispose()
        page.locator("#release").click()
        let cancelled = page.locator("#update-result").text_content()
        assert_eq(page.locator("#busy").text_content(), Some("false"))
        assert_true(page.locator("#upload-progress").is_hidden())
        @async.sleep(600)
        assert_eq(page.locator("#update-result").text_content(), cancelled)
        assert_eq(fixture.count("posts"), 2)
      },
      command="start/\{lang}/upload",
      timeout=40000,
    )
  }
}

///|
async test "Recovery validates confirmation and keeps completed writes locked" {
  for lang in ["en", "zh-CN"] {
    @runner.browser(
      (fixture, browser) => {
        let page = browser.new_page()
        page.set_default_timeout(5000)
        let errors = []
        let error_listener = page.on_page_error(error => errors.push(error))
        defer error_listener.dispose()
        errdefer println(errors.join("\n"))
        ignore(page.goto(fixture.url()))
        page.locator("#install:enabled").wait_for()
        page
        .locator("#bundle")
        .set_input_files_full(
          Record(
            @playwright.LocatorSetInputFilesArgFilesRecord::new(
              name="fixture.bin",
              mime_type="application/octet-stream",
              buffer=Bytes::make(1024, b'\x5a'),
            ),
          ),
        )
        page.locator("#filename").filter(has_text="fixture.bin").wait_for()
        page.locator("#approval").fill("invalid")
        page.locator("#approve").check()
        page.locator("#install").click()
        assert_eq(fixture.count("posts"), 0)
        page.locator("#approval").fill("0123456789abcdef")
        page.locator("#install").click()
        page
        .locator("#update-result")
        .filter(
          has_text=if lang == "en" { "Installed" } else { "安装完成" },
        )
        .wait_for()
        assert_eq(fixture.count("posts"), 1)
        assert_eq(fixture.count("uploaded"), 1024)
        assert_eq(fixture.ask("valid-upload"), "true")
        fixture.act("idle")
        assert_true(page.locator("#install").is_disabled())
        assert_true(page.locator("#bundle").is_disabled())
        assert_eq(errors, [])
      },
      command="start/\{lang}/recovery",
    )
  }
}
