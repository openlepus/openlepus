///|
#external
pub type RescueFixture

///|
extern "js" fn RescueFixture::posts(self : RescueFixture) -> Int32 = "(f) => f.posts"

///|
extern "js" fn RescueFixture::loads(self : RescueFixture) -> Int32 = "(f) => f.loads"

///|
extern "js" fn RescueFixture::requests(self : RescueFixture) -> Int32 = "(f) => f.streams.length"

///|
extern "js" fn RescueFixture::disconnect(self : RescueFixture) -> Unit = "(f) => f.streams[0].res.destroy()"

///|
extern "js" fn RescueFixture::retired(self : RescueFixture) -> Bool = "(f) => f.streams[1].closed"

///|
extern "js" fn RescueFixture::send(
  self : RescueFixture,
  state : String,
) -> Unit =
  #| (f, state) => f.events.write("data: blank " + state + "\n\n")

///|
extern "js" fn RescueFixture::diagnostic(
  self : RescueFixture,
  message : String,
) -> Unit = "(f, s) => f.diagnostic(s)"

///|
async fn RescueFixture::expect_requests(
  self : RescueFixture,
  count : Int32,
) -> Unit {
  for i = 0; i < 100 && self.requests() < count; i = i + 1 {
    @async.sleep(10)
  }
  assert_eq(self.requests(), count, msg="expected a fresh event request")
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
  fixture : RescueFixture,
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
  let session = page.context().new_cdp_session(Page(page))
  ignore(session.send("Network.enable"))
  let trace = []
  let network = session.on_event(event => record(trace, event))
  defer network.dispose()
  defer fixture.diagnostic(diagnostic(trace, fixture.posts(), errors))
  freeze(page)
  ignore(page.goto(url))
  let check = page.locator("#check")
  let idle = page.locator("#activity[data-state=idle]")
  let stale = page.locator("#activity[data-state=stale]")
  idle.wait_for(state=Attached)
  assert_true(check.is_enabled())
  fixture.disconnect()
  stale.wait_for(state=Attached)
  assert_eq(stale.text_content(), Some(message))
  assert_true(check.is_disabled())
  page.clock().run_for(1000L)
  fixture.expect_requests(2)
  page.clock().run_for(3000L)
  assert_true(
    check.is_disabled(),
    msg="a silent connection cannot restore authority",
  )
  page.clock().run_for(1000L)
  fixture.expect_requests(3)
  assert_true(
    fixture.retired(),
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
  fixture : RescueFixture,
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
  assert_eq(fixture.loads(), 1)
  let install = page.locator("#install")
  assert_true(install.is_disabled())
  fixture.send("checking")
  let ready = page.wait_for_function_full(
    String("!!document.querySelector('#install').onclick"),
    polling=Float(50.0),
    timeout=3000,
  )
  ready.dispose()
  assert_eq(
    page.locator("#activity").get_attribute("data-state"),
    Some("checking"),
  )
  assert_true(install.is_disabled())
  fixture.send("idle")
  page.locator("#install:enabled").wait_for(timeout=3000)
  assert_eq(fixture.loads(), 2)
}

///|
/// Keep Node test selection and cancellation at the runner boundary.
#export_name("rescueSubscription")
pub fn rescue_subscription(
  fixture : RescueFixture,
  url : String,
  lang : String,
  module_stall : Bool,
  signal : @js_async.AbortSignal,
) -> @js_async.Promise[Unit] {
  @js_async.Promise::from_async(
    () => {
      let browser = @playwright.Engine::Chromium
        .driver()
        .launch(channel="chrome")
      defer @async.protect_from_cancel(() => browser.close())
      if module_stall {
        transfer(browser.new_page(), fixture, url)
      } else {
        reconnect(browser.new_page(service_workers=Block), fixture, url, lang)
      }
      assert_eq(
        fixture.posts(),
        0,
        msg="recovery never submits a disk check or write",
      )
    },
    abort_signal=signal,
  )
}
