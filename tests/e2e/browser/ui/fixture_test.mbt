///|
struct Dashboard {
  page : @pw.Page
  network : @js.Any
  data : @js.Any
  errors : Array[String]
  watches : Array[@js.Any]
  mut topics : Array[String]
  mut revision : Int32
  mut outage : Bool
  mut rejection : @js.Any
  mut last : @js.Any
  mut memory_removed : Bool
  mut refresh : Bool
}

///|
fn Dashboard::values(
  self : Dashboard,
  kind : String,
  keys : Array[String],
) -> @js.Any {
  self.revision += 1
  @js.from_entries([
    ("type", @js.any(kind)),
    ("revision", @js.any(self.revision.to_string())),
    ("data", @js.from_entries(keys.map(k => (k, self.data[k])))),
  ])
}

///|
fn Dashboard::select(
  self : Dashboard,
  selection : @js.Any,
  first : Bool,
) -> @js.Any {
  let selected = @js.array_from(selection["topics"]).map(v => v.to_string())
  if self.topics.contains("system.memory") &&
    !selected.contains("system.memory") {
    self.memory_removed = true
  }
  self.topics = selected
  let watch = selection["watch"]
  if !@js.is_nullish(watch) ||
    (
      !first &&
      !@js.is_nullish(self.last) &&
      !@js.is_nullish(self.last["watch"])
    ) {
    self.watches.push(if @js.is_nullish(watch) { @js.null() } else { watch })
  }
  let refreshing = !first &&
    !@js.is_nullish(self.last) &&
    @js.json_stringify(self.last) == @js.json_stringify(selection)
  self.last = selection
  self.revision = 0
  if !@js.is_nullish(self.rejection) {
    let failure = self.rejection
    self.rejection = @js.null()
    self.last = @js.null()
    return failure
  }
  if refreshing {
    self.refresh = true
    return @js.new_object()
  }
  let frame = if self.outage {
    @js.json_parse("{\"type\":\"unavailable\"}")
  } else {
    self.values("snapshot", selected)
  }
  @js.from_entries([("frame", frame)])
}

///|
async fn Dashboard::publish(self : Dashboard, frame : @js.Any) -> Unit {
  ignore(
    self.page.evaluate("window.emitEvent(" + @js.json_stringify(frame) + ")"),
  )
}

///|
async fn Dashboard::push(
  self : Dashboard,
  changes~ : @js.Any = @js.new_object(),
) -> Unit {
  ignore(@js.object_assign(self.data, changes))
  self.publish(
    self.values("update", ["network.status"] + @js.object_keys(changes)),
  )
}

///|
async fn Dashboard::tick(self : Dashboard, seconds : Int32) -> Unit {
  self.network["traffic"] = @js.from_entries([
    ("at_ms", @js.any((1000 * seconds).to_string())),
    ("interval_ms", @js.any("1000")),
    ("download_bps", @js.any((seconds - 100).to_double() * 1000000.0)),
    ("upload_bps", @js.any(0)),
  ])
  self.push(
    changes=@js.from_entries([("system.uptime", @js.any(seconds.to_string()))]),
  )
}

///|
async fn Dashboard::interrupt(self : Dashboard) -> Unit {
  self.outage = true
  self.publish(@js.json_parse("{\"type\":\"unavailable\"}"))
}

///|
async fn Dashboard::reconnect(self : Dashboard) -> Unit {
  self.outage = false
  self.publish(self.values("snapshot", self.topics))
}

///|
async fn Dashboard::close(self : Dashboard) -> Unit {
  @async.protect_from_cancel(() => self.page.close())
  assert_eq(self.errors, [])
}

///|
async fn dashboard(
  browser : @pw.Browser,
  lang : String,
  origin~ : String = "http://127.0.0.1",
  radio_only~ : Bool = false,
  fixed_time? : Int64,
) -> Dashboard {
  let page = browser.new_page(
    locale=lang,
    timezone_id="Asia/Shanghai",
    viewport=Record(
      @pw.BrowserNewPageOptionViewportRecord::new(width=390, height=844),
    ),
    has_touch=true,
    reduced_motion=ReducedMotion(Reduce),
    service_workers=Block,
  )
  if fixed_time is Some(t) {
    page.clock().set_fixed_time(t)
  }
  page.set_default_timeout(5000)
  let errors = []
  ignore(page.on_page_error(e => errors.push(e)))
  let root = @env.get_env_var("OPENLEPUS_ROOT").unwrap_or(
    @env.current_dir().unwrap() + "/../../..",
  )
  let out = @env.get_env_var("OPENLEPUS_BUILD_DIR").unwrap_or("_build")
  let build = if out.has_prefix("/") { out } else { root + "/" + out }
  let files : Map[String, String] = {
    "/": build + "/pages/system-" + lang + ".html",
    "/style.css": build + "/pages/style.css",
    "/bridge.js": build + "/pages/bridge.js",
    "/transfer.js": build + "/pages/transfer.js",
    "/web.wasm": build +
    "/wasm-gc/debug/build/openlepus/dashboard/dashboard.wasm",
  }
  for name in ["mark.webp", "gateway.webp", "icons.svg"] {
    files["/" + name] = root + "/apps/dashboard/public/" + name
  }
  ignore(
    page.route(
      "**/*",
      route => {
        let url = @js.new(@js.global_this()["URL"], [
          @js.any(route.request().url()),
        ])
        let path = url["pathname"].to_string()
        guard url["origin"].to_string() == origin &&
          route.request().http_method() == "GET" &&
          files.get(path) is Some(file) else {
          errors.push("unexpected request " + path)
          return route.abort()
        }
        route.fulfill_full(path=file)
      },
      on_error=e => errors.push(e),
    ),
  )
  let network = @js.json_parse(
    (
      #|{"controller":"Current","wan":{"address":"192.0.2.2/24","rx":"100","tx":"200"},
      #|"lan":{"address":"10.42.0.1/24","rx":"200","tx":"100"},"online":true,
      #|"evidence":{"sampled_at":"100","internet":"Unverified","wired_dhcp_epoch":"100",
      #|"gateway_ping":{"target":"192.0.2.1","at":"100","result":"Reply"},
      #|"radio":{"source":"AccessPoint","at":"100","state":"Ready","stations_known":true}},
      #|"settings":{"wan_mode":"Static","wan":"192.0.2.2","wan_prefix":24,"gateway":"192.0.2.1",
      #|"resolver":"192.0.2.1","lan":"10.42.0.1","lan_prefix":24,"first":"10.42.0.100","last":"10.42.0.150","allow_http":true},
      #|"wireless":{"enabled":true,"ssid":"Example","stations":[],"deadline":0,"notice":""},
      #|"release":"test","slot":"A","trial":false,"deadline":0,"leases":[]}
    ),
  )
  let data = @js.json_parse(
    (
      #|{"system.uptime":"100","system.hostname":"example","system.memory":{"total_bytes":"536870912","available_bytes":"268435456"},"system.maintenance":"Idle"}
    ),
  )
  data["network.status"] = network
  let d : Dashboard = {
    page,
    network,
    data,
    errors,
    watches: [],
    topics: [],
    revision: 0,
    outage: false,
    rejection: @js.null(),
    last: @js.null(),
    memory_removed: false,
    refresh: false,
  }
  ignore(
    page.expose_function(
      "selectReadings",
      @pw.JsFunction::from_callback(args => {
        let result = d.select(
          @js.any(args[0]),
          @js.equal(@js.any(args[1]), @js.any(true)),
        )
        @pw.JsValue::from_json(try! @json.parse(@js.json_stringify(result)))
      }),
    ),
  )
  if radio_only {
    ignore(page.add_init_script("window.radioOnly=true"))
  }
  ignore(
    page.add_init_script_full(
      Record(
        @pw.PageAddInitScriptArgScriptRecord::new(
          path=root +
            "/tests/e2e/browser/_build/js/debug/build/ui/probe/probe.js",
        ),
      ),
    ),
  )
  ignore(page.goto(origin))
  page.locator("#status[data-state=fresh]").wait_for()
  let keys = d.topics.copy()
  keys.sort_by((a, b) => a.compare(b))
  let expected = if radio_only {
    ["network.status", "system.uptime"]
  } else {
    ["network.status", "system.hostname", "system.maintenance", "system.uptime"]
  }
  expected.sort_by((a, b) => a.compare(b))
  assert_eq(keys, expected)
  d
}

///|
async fn run_case(run : async () -> Unit) -> Unit {
  @async.with_timeout(40000, run)
}

///|
async fn until(done : () -> Bool) -> Unit {
  @async.with_timeout(5000, () => {
    while !done() {
      @async.sleep(15)
    }
  })
}

///|
fn items(values : Array[@js.Any]) -> @js.Any {
  @js.any(FixedArray::makei(values.length(), i => values[i]))
}

///|
fn remove_key(obj : @js.Any, key : String) -> Unit {
  ignore(
    @js.global_this()["Reflect"]._call("deleteProperty", [obj, @js.any(key)]),
  )
}

///|
fn theme_of(name : String) -> @pw.ColorScheme {
  if name == "dark" {
    Dark
  } else {
    Light
  }
}

///|
fn as_value(obj : @js.Any) -> @pw.JsValue raise {
  @pw.JsValue::from_json(@json.parse(@js.json_stringify(obj)))
}

///|
let browser_slot : @async.Mutex = @async.Mutex()

///|
/// Playwright serializes the locator callback in the browser. Send only a
/// fixed entry point and pass the operation separately as a string argument.
let element_probe : @pw.JsFunction = @js.identity(
  @js.new(@js.global_this()["Function"], [
    @js.any("element"),
    @js.any("name"),
    @js.any("return window.inspectElement(element, name)"),
  ]),
)

///|
async fn inspect_page(
  page : @pw.Page,
  op : String,
  arg~ : @js.Any = @js.null(),
) -> @js.Any {
  let args = @js.json_stringify(items([@js.any(op), arg]))
  @js.any(page.evaluate_full(String("window.inspectDocument(..." + args + ")")))
}

///|
async fn respond(route : @pw.Route, reply : @js.Any) -> Unit {
  let status : Int32? = @js.identity_option(reply["status"])
  let body : String? = @js.identity_option(reply["body"])
  let content_type : String? = @js.identity_option(reply["contentType"])
  let json = if @js.is_undefined(reply["json"]) {
    None
  } else {
    Some(as_value(reply["json"]))
  }
  let headers : Map[String, String] = Map([])
  if !@js.is_nullish(reply["headers"]) {
    for key in @js.object_keys(reply["headers"]) {
      headers[key] = reply["headers"][key].to_string()
    }
  }
  route.fulfill_full(
    status?,
    content_type?,
    headers~,
    json?,
    body?=body.map(v => @pw.RouteFulfillOptionBody::String(v)),
  )
}

///|
#callsite(autofill(loc))
fn[A, B] same(
  actual : A,
  expected : B,
  msg~ : String = "",
  loc~ : SourceLoc,
) -> Unit raise {
  let a = @json.parse(@js.json_stringify(@js.any(actual)))
  let b = @json.parse(@js.json_stringify(@js.any(expected)))
  if msg.is_empty() {
    assert_eq(a, b, loc~)
  } else {
    assert_eq(a, b, msg~, loc~)
  }
}

///|
#callsite(autofill(loc))
fn matches(actual : String, pattern : String, loc~ : SourceLoc) -> Unit raise {
  let re = @js.new(@js.global_this()["RegExp"], [@js.any(pattern)])
  assert_true(
    re._call("test", [@js.any(actual)]).cast(),
    msg=actual + " missing " + pattern,
    loc~,
  )
}

///|
#callsite(autofill(loc))
fn excludes(actual : String, pattern : String, loc~ : SourceLoc) -> Unit raise {
  let re = @js.new(@js.global_this()["RegExp"], [@js.any(pattern)])
  assert_false(
    re._call("test", [@js.any(actual)]).cast(),
    msg=actual + " unexpectedly matches " + pattern,
    loc~,
  )
}

///|
async fn Dashboard::history(
  self : Dashboard,
  data : @js.Any,
  watch? : String,
) -> Unit {
  self.publish(
    @js.from_entries([
      ("type", @js.any("history")),
      (
        "watch",
        if watch is Some(id) {
          @js.any(id)
        } else {
          self.watches.last().unwrap()
        },
      ),
      ("data", data),
    ]),
  )
}

///|
async fn Dashboard::progress(
  self : Dashboard,
  stage : @js.Any,
  watch? : String,
) -> Unit {
  self.publish(
    @js.from_entries([
      ("type", @js.any("progress")),
      (
        "watch",
        if watch is Some(id) {
          @js.any(id)
        } else {
          self.watches.last().unwrap()
        },
      ),
      ("stage", stage),
    ]),
  )
}

///|
async fn Dashboard::close_history(
  self : Dashboard,
  status? : Int32,
  code~ : String = "",
) -> Unit {
  self.rejection = if status is Some(s) {
    @js.from_entries([("status", @js.any(s)), ("code", @js.any(code))])
  } else {
    @js.null()
  }
  self.outage = false
  self.last = @js.null()
  self.publish(@js.null())
}

///|
async fn wait_page(
  page : @pw.Page,
  op : String,
  arg~ : @js.Any = @js.null(),
) -> Unit {
  let args = @js.json_stringify(items([@js.any(op), arg]))
  page.wait_for_function("window.inspectDocument(..." + args + ")")
}

///|
fn[A, B] different(actual : A, expected : B) -> Unit raise {
  assert_not_eq(
    @js.json_stringify(@js.any(actual)),
    @js.json_stringify(@js.any(expected)),
  )
}

///|
fn number(v : @js.Any) -> Double {
  v.cast()
}

///|
fn[T] vector(xs : Array[T]) -> @js.Any {
  items(xs.map(x => @js.any(x)))
}
