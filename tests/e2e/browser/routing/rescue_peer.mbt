///|
priv struct NetworkRead {
  id : String
  start : Double
  mut status : String
  mut elapsed : Double
  events : Array[(Double, String)]
}

///|
fn record_rescue(
  origin : String,
  docs : Array[NetworkRead],
  streams : Array[NetworkRead],
  event : @pw.CDPSessionEventEvent,
) -> Unit {
  guard event.params() is Some(p) && !p.get("requestId").is_nullish() else {
    return
  }
  let id = p.get("requestId").text()
  let time = @string.parse_double(p.get("timestamp").text()) catch {
    _ => return
  }
  if event.http_method() == "Network.requestWillBeSent" {
    let row : NetworkRead = {
      id,
      start: time,
      status: "",
      elapsed: -1.0,
      events: [],
    }
    if p.get("request").get("url").text() == origin + "/events" {
      streams.push(row)
    }
    if p.get("type").text() == "Document" {
      docs.push(row)
    }
  }
  for list in [docs, streams] {
    for r in list {
      if r.id != id {
        continue
      }
      match event.http_method() {
        "Network.responseReceived" =>
          r.status = p.get("response").get("status").text()
        "Network.loadingFinished" => r.elapsed = time - r.start
        "Network.eventSourceMessageReceived" =>
          r.events.push((time, p.get("data").text()))
        _ => ()
      }
    }
  }
}

///|
async fn rescue_peer(port : String, timeout : Int32) -> Unit {
  let mode = option("PEER")
  let media = option("MEDIA")
  let loopback = "http://127.0.0.1:" + port
  let origin = if mode == "dns" { "http://rescue.test" } else { loopback }
  let proxy = if mode == "dns" {
    Some(@pw.BrowserTypeLaunchOptionProxy::new(server=loopback))
  } else {
    None
  }
  let args = ["--disable-background-networking", "--dns-prefetch-disable"]
  if proxy is None {
    args.push("--no-proxy-server")
  }
  let started = @async.now()
  let mut setup = "launch"
  errdefer (if setup != "" {
    println(
      "Rescue peer mode=\{mode} media=\{media} phase=\{setup} elapsed_ms=\{@async.now()-started}",
    )
  })
  let browser = @pw.driver()
    .chromium()
    .launch(channel="chrome", args=FixedArray::from_array(args), proxy?)
  defer @async.protect_from_cancel(() => browser.close())
  setup = "page setup"
  let page = rescue_page(browser)
  page.set_default_timeout(10000)
  // Start the peer only once Chrome can navigate. Cold browser setup is
  // bounded by the outer isolated case, outside the two heartbeat windows.
  setup = "attach"
  act("ready")
  println(
    "Rescue peer mode=\{mode} media=\{media} setup_ms=\{@async.now()-started}",
  )
  setup = ""
  @async.with_timeout(timeout, () => observe_rescue(page, mode, media, origin))
}

///|
async fn observe_rescue(
  page : @pw.Page,
  mode : String,
  media : String,
  origin : String,
) -> Unit {
  let scan = media == "unverified"
  let streams : Array[NetworkRead] = []
  let docs : Array[NetworkRead] = []
  let errors : Array[String] = []
  let mut index = 0
  let mut phase = "network trace"
  errdefer {
    let counts = streams
      .map(stream => stream.events.length().to_string())
      .join(",")
    println(
      "Rescue peer mode=\{mode} media=\{media} page=\{index} phase=\{phase} documents=\{docs.length()} stream_events=\{counts} errors=\{errors.length()}",
    )
  }
  let session = page.context().new_cdp_session(Page(page))
  ignore(session.send("Network.enable"))
  let trace = session.on_event(e => record_rescue(origin, docs, streams, e))
  defer trace.dispose()
  let listener = page.on_page_error(e => errors.push(e))
  defer listener.dispose()
  let allow = page.route(
    "**/*",
    r => {
      if r.request().url().has_prefix(origin + "/") {
        r.continue_()
      } else {
        errors.push("outside origin")
        r.abort()
      }
    },
    on_error=e => errors.push(e),
  )
  defer @async.protect_from_cancel(() => allow.dispose())
  let headings = match media {
    "missing" => ["未检测到系统盘", "No system disk detected"]
    "damaged" => ["系统镜像头无效", "Invalid system image header"]
    "unverified" => ["未发现已知磁盘布局"]
    _ => fail("unknown Rescue media")
  }
  for i, title in headings {
    index = i
    phase = "navigation"
    let url = origin + (if i == 0 { "/" } else { "/en" })
    if i == 0 {
      assert_eq(page.goto(origin).unwrap().status(), 200)
    } else {
      page.set_viewport_size(width=1024, height=768)
      page.locator("#language").click()
      page.wait_for_url(url)
    }
    phase = "initial event"
    page.locator("#activity[data-state=idle]").wait_for(state=Attached)
    assert_eq(page.url(), url)
    assert_eq(
      page.locator("html").get_attribute("lang"),
      Some(if i == 0 { "zh-CN" } else { "en" }),
    )
    assert_eq(page.locator("h1").get_attribute("data-state"), Some(media))
    assert_eq(page.locator("h1").text_content(), Some(title))
    @runner.check_width(page, image=true)
    assert_eq(docs.length(), i + 1)
    assert_eq(docs[i].status, "200")
    assert_true(docs[i].elapsed >= 0.0 && docs[i].elapsed < 3.0)
    assert_eq(streams.length(), i + 1)
    let stream = streams[i]
    assert_eq(stream.status, "200")
    assert_eq(stream.events.length(), 1)
    let (at, data) = stream.events[0]
    assert_true(at >= stream.start && at - stream.start < 3.0)
    assert_eq(data, media + " idle")
    if scan {
      phase = "media scan"
      let mut status = 0
      let response = page.on_response(r => {
        if r.url() == origin + "/check" {
          status = r.status()
        }
      })
      defer response.dispose()
      page.locator("#check").click()
      while stream.events.length() < 2 {
        @async.sleep(10)
      }
      assert_eq(stream.events[1].1, "unverified checking")
      act("renew")
      assert_false(stream.events.any(event => event.1 == "blank idle"))
      page.locator("h1[data-state=blank]").wait_for()
      // SSE and the POST response use independent connections. Seeing the
      // completed scan does not establish that Playwright delivered on_response.
      assert_eq(response_status(() => status), 204)
      assert_eq(page.locator("#check").count(), 0)
      assert_eq(stream.events.last().unwrap().1, "blank idle")
    } else {
      for j in 0..<5 {
        phase = "reload \{j}"
        let renew = j == 2 &&
          mode != "static" &&
          i == (if media == "missing" { 0 } else { 1 })
        @async.with_task_group(g => {
          if renew {
            g.spawn_bg(() => act("renew"))
          }
          assert_eq(page.call_probe("reloadDocument"), true)
        })
        if renew {
          @async.sleep(1200)
          act("renew")
        }
        @async.sleep(400)
      }
    }
    phase = "heartbeat"
    let n = stream.events.length()
    let previous = stream.events[n - 1]
    @async.with_timeout(10000, () => {
      while stream.events.length() == n {
        @async.sleep(30)
      }
    })
    assert_eq(streams.length(), i + 1)
    let next = stream.events[n]
    let gap = next.0 - previous.0
    assert_eq(next.1, previous.1)
    assert_true(gap >= 4.0 && gap < 10.0)
  }
  phase = "page errors"
  assert_eq(errors, [])
  phase = "cleanup"
}
