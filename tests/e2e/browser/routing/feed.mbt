///|
struct Lab {
  browser : @pw.Browser
  origin : String
  readers : Array[(@pw.Page, Reader)]
}

///|
struct Reader {
  mut current : Feed?
  mut private_field : Bool
  trace : Array[String]
}

///|
/// Keep only recent subscription metadata. Never record response bodies,
/// request headers, query strings or the page's configuration.
fn Reader::record(self : Reader, event : String) -> Unit {
  if self.trace.length() == 32 {
    ignore(self.trace.remove(0))
  }
  self.trace.push(@env.now().to_string() + " " + event)
}

///|
fn Reader::report(self : Reader, phase : String, history : Bool) -> Unit {
  let current = match self.current {
    Some(feed) =>
      "\{feed.id} history=\{feed.history} closed=\{feed.closed} queued=\{feed.frames.length()}"
    None => "none"
  }
  println(
    "dashboard observation failed phase=\{phase} history=\{history} current=\{current}",
  )
  for event in self.trace {
    println("dashboard observation \{event}")
  }
}

///|
struct Feed {
  id : String
  history : Bool
  mut closed : Bool
  frames : Array[@js.Any]
}

///|
struct Subscription {
  feed : Feed
  data : @js.Any
}

///|
async fn observe(
  feed : Feed,
  timeout : Int32,
  predicate : (@js.Any) -> Bool raise,
) -> @js.Any {
  @async.with_timeout(timeout, () => {
    for ;; {
      if !feed.frames.is_empty() {
        let frame = feed.frames.remove(0)
        if predicate(frame) {
          break frame
        }
      } else {
        guard !feed.closed else { fail("dashboard observation ended") }
        @async.sleep(15)
      }
    }
  })
}

///|
async fn Reader::next(self : Reader, history~ : Bool = false) -> Feed {
  @async.with_timeout(30000, () => {
    for ;; {
      if self.current is Some(feed) && (!history || feed.history) {
        break feed
      }
      @async.sleep(20)
    }
  })
}

///|
async fn Lab::open(
  self : Lab,
  english~ : Bool = false,
  mobile~ : Bool = false,
  locale? : String,
  activity? : Activity,
) -> @pw.Page {
  let page = if english || mobile {
    self.browser.new_page(
      locale=if locale is Some(value) {
        value
      } else if mobile {
        if english {
          "en-US"
        } else {
          "zh-CN"
        }
      } else {
        "en-GB"
      },
      viewport=Record(
        @pw.BrowserNewPageOptionViewportRecord::new(width=390, height=844),
      ),
    )
  } else {
    self.browser.new_page(locale="zh-CN")
  }
  if activity is Some(trace) {
    ignore(
      page.on_request(req => {
        if req.http_method() == "POST" {
          if req.url().has_suffix("/api/v1/events") {
            if req.post_data() is Some(body) &&
              (Some(@json.parse(body)) catch { _ => None })
              is Some({ "watch": String(id), .. }) &&
              !id.is_empty() {
              trace.watches += 1
            }
          } else {
            trace.posts.push(
              req
              .url()
              .strip_prefix(self.origin)
              .unwrap_or(req.url()[:])
              .to_owned(),
            )
          }
        }
      }),
    )
  }
  let reader : Reader = { current: None, private_field: false, trace: [], }
  self.readers.push((page, reader))
  ignore(
    page.on_response(response => {
      if response.url().has_suffix("/api/v1/events") {
        reader.record("HTTP events response " + response.status().to_string())
      }
      for asset in ["/bridge.js", "/transfer.js", "/web.wasm"] {
        if response.url().has_suffix(asset) {
          reader.record(
            "asset " + asset + " response " + response.status().to_string(),
          )
        }
      }
    }),
  )
  ignore(
    page.on_request_failed(request => {
      let reason = request
        .failure()
        .map(failure => failure.error_text())
        .unwrap_or("unknown")
      if request.url().has_suffix("/api/v1/events") {
        reader.record("HTTP events request failed " + reason)
      }
      for asset in ["/bridge.js", "/transfer.js", "/web.wasm"] {
        if request.url().has_suffix(asset) {
          reader.record("asset " + asset + " request failed " + reason)
        }
      }
    }),
  )
  ignore(page.on_page_error(_ => reader.record("page JavaScript error")))
  ignore(
    page.expose_function(
      "dashboardObservation",
      @pw.JsFunction::from_callback(args => {
        let id = @js.any(args[0]).to_string()
        let payload = @js.any(args[1])
        if @js.is_null(payload) {
          reader.record("stream opened " + id)
          if reader.current is Some(old) {
            old.closed = true
          }
          reader.current = Some({
            id,
            history: @js.any(args[2]).to_string() == "true",
            closed: false,
            frames: [],
          })
        } else if reader.current is Some(feed) && feed.id == id {
          let text = payload.to_string()
          if text == "" {
            feed.closed = true
            reader.record("stream closed " + id)
          } else {
            if text.contains("\"password\"") {
              reader.private_field = true
            }
            if feed.frames.length() >= 128 {
              ignore(feed.frames.remove(0))
            }
            let frame = @js.json_parse(text)
            match frame["type"].to_string() {
              "snapshot" => reader.record("snapshot " + id)
              "unavailable" => reader.record("unavailable " + id)
              _ => ()
            }
            if activity is Some(trace) {
              trace.record(frame, text) catch {
                err => trace.error = Some(err)
              }
            }
            feed.frames.push(frame)
          }
        }
        @js.undefined().cast()
      }),
    ),
  )
  ignore(
    page.add_init_script_full(
      Record(
        @pw.PageAddInitScriptArgScriptRecord::new(
          path=@env.get_env_var("OPENLEPUS_ROOT").unwrap() +
            "/tests/e2e/browser/_build/js/debug/build/routing/probe/probe.js",
        ),
      ),
    ),
  )
  ignore(page.goto(self.origin))
  page
  .locator(
    if english {
      "html[lang=en] #status[data-state=fresh]"
    } else {
      "#status[data-state=fresh]"
    },
  )
  .wait_for()
  page
}

///|
async fn Lab::second(self : Lab, _page : @pw.Page) -> @pw.Page {
  self.open(english=true)
}

///|
async fn Lab::admin(
  self : Lab,
  radio~ : Bool = false,
  shared~ : Bool = false,
  english~ : Bool = false,
  check~ : Bool = true,
  activity? : Activity,
) -> @pw.Page {
  let page = self.open(english~, mobile=activity is Some(_), activity?)
  let feed = self.readers.last().unwrap().1.next()
  let names = ["Forwarding", "LanDhcpDns", "ManagementProxy"]
  if radio {
    names.push("AccessPoint")
    if !shared {
      names.push("WirelessDhcpDns")
    }
  }
  ignore(
    observe(feed, 15000, frame => {
      let net = frame_network(frame)
      if @js.is_undefined(net) || @js.is_undefined(net["health"]) {
        return false
      }
      let health : FixedArray[@js.Any] = net["health"].cast()
      if health.length() != names.length() {
        return false
      }
      let found = []
      for item in health {
        if item["condition"].to_string() != "Ready" {
          return false
        }
        ignore(number(item["repairs"]))
        found.push(item["service"].to_string())
      }
      for name in names {
        assert_true(found.contains(name))
      }
      assert_eq(json(net["controller"]), "Current")
      true
    }),
  )
  if check {
    ignore(control("https"))
  }
  page
}

///|
fn frame_network(frame : @js.Any) -> @js.Any {
  if @js.is_undefined(frame["data"]) || @js.is_null(frame["data"]) {
    @js.undefined()
  } else {
    frame["data"]["network.status"]
  }
}

///|
async fn Lab::subscription(
  self : Lab,
  page : @pw.Page,
  history~ : Bool = false,
) -> Subscription {
  for (view, reader) in self.readers {
    if physical_equal(view, page) {
      return reader.navigate(
        history,
        notify => {
          let listener = page.on_frame_navigated(frame => {
            notify(physical_equal(frame, page.main_frame()))
          })
          () => listener.dispose()
        },
        () => ignore(page.reload()),
        () => page.locator("#status[data-state=fresh]").wait_for(),
      )
    }
  }
  fail("unobserved page")
}

///|
async fn Lab::reload(self : Lab, page : @pw.Page) -> @js.Any {
  self.subscription(page).data["network.status"]
}

///|
/// A reconnect in the old document cannot satisfy the new navigation.
async fn Reader::navigate(
  self : Reader,
  history : Bool,
  listen : ((Bool) -> Unit) -> () -> Unit,
  reload : async () -> Unit,
  fresh : async () -> Unit,
  timeout~ : Int32 = 30000,
) -> Subscription {
  let mut committed = false
  let mut phase = "reload"
  let previous_document = self.current.map(feed => {
    feed.id.split("/").to_array()[0].to_owned()
  })
  self.record("reload requested")
  errdefer self.report(phase, history)
  let dispose = listen(main => {
    if main {
      self.record(
        "main frame navigated, previous stream " +
        self.current.map(feed => feed.id).unwrap_or("none"),
      )
      match (previous_document, self.current) {
        (Some(previous), Some(feed)) if feed.id.contains("/") &&
          feed.id.split("/").to_array()[0] != previous => ()
        _ => self.current = None
      }
      committed = true
    }
  })
  defer dispose()
  reload()
  guard committed else { fail("main document did not navigate") }
  // Reboot recovery can retire the first connection before any snapshot.
  // Follow that document's normal reconnects within one deadline. This does
  // not relax observe(), which still checks continuity for an established feed.
  let mut document : String? = None
  phase = "wait for ready snapshot"
  @async.with_timeout(timeout, () => {
    for ;; {
      if self.current is Some(feed) {
        let origin = feed.id.split("/").to_array()[0].to_owned()
        if previous_document != Some(origin) && document is None {
          document = Some(origin)
        }
        if document == Some(origin) && (!history || feed.history) {
          phase = "wait for snapshot from " + feed.id
          while !feed.frames.is_empty() {
            let frame = feed.frames.remove(0)
            if frame["type"].to_string() == "snapshot" {
              phase = "wait for fresh dashboard"
              fresh()
              // A completed HTTP/1.1 batch can already hold a valid snapshot.
              // The page must be fresh and this must still be its current feed.
              if self.current is Some(current) && physical_equal(current, feed) {
                return { feed, data: frame["data"], }
              }
              break
            }
          }
        }
      }
      @async.sleep(15)
    }
  })
}
