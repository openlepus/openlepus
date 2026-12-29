///|
/// This package runs inside Chrome before the dashboard loads. Playwright
/// reads named properties and sends mode changes as DOM events.
let window : @js.Any = @js.global_this()

///|
let doc : @js.Any = window["document"]

///|
fn element(selector : String) -> @js.Any {
  doc._call("querySelector", [@js.any(selector)])
}

///|
fn expose(name : String, get : () -> @js.Any) -> Unit {
  ignore(@object.Object::defineProperty(window, name, get~))
}

///|
fn now() -> Double {
  window["performance"]._call("now", []).cast()
}

///|
fn main {
  expose("cursorAligned", cursor_aligned)
  expose("dashboardLayout", layout)
  expose("dashboardReadings", () => {
    @js.from_entries([
      ("name", element("#hostname")["textContent"]),
      ("total", element("#total")["dataset"]["bytes"]),
      ("available", element("#available")["dataset"]["bytes"]),
      ("uptime", element("#uptime")["dataset"]["seconds"]),
    ])
  })
  expose("dashboardScheme", () => {
    window._call("getComputedStyle", [doc["documentElement"]])["colorScheme"]
  })
  expose("systemStatus", () => {
    @js.any(
      @js.from_async(async fn() {
        let options = @js.from_entries([
          ("signal", window["AbortSignal"]._call("timeout", [@js.any(4000)])),
        ])
        let pending : @js.Promise[@js.Any] = window
          ._call("fetch", [@js.any("/api/v1/system"), options])
          .cast()
        pending.wait()["status"]
      }),
    )
  })
  match window["location"]["hash"].to_string() {
    "#faults" => faults()
    "#readers" => readers()
    "#guest" => watch_guest()
    _ => ()
  }
}

///|
fn layout() -> @js.Any {
  let grid = window._call("getComputedStyle", [element(".dashboard")])
  let columns = grid["gridTemplateColumns"].to_string().split(" ").count()
  let left = element(".device h2")._call("getBoundingClientRect", [])["left"]
  let images = @js.array_from(doc["images"]).every(img => {
    let width : Int32 = img["naturalWidth"].cast()
    width > 0
  })
  let icons = @js.array_from(
    doc._call("querySelectorAll", [@js.any("svg:has(>use)")]),
  ).every(icon => {
    let visible : Bool = icon._call("checkVisibility", []).cast()
    !visible || !@js.equal(icon._call("getBBox", [])["width"], @js.any(0))
  })
  @js.from_entries([
    ("columns", @js.any(columns)),
    ("left", left),
    ("images", @js.any(images)),
    ("icons", @js.any(icons)),
  ])
}

///|
/// Exercise a real fetch from the CSS document's origin. Return only metadata.
async fn request(topics : FixedArray[String]) -> @js.Any {
  let body = @js.json_stringify(@js.from_entries([("topics", @js.any(topics))]))
  let options = @js.from_entries([
    ("method", @js.any("POST")),
    ("body", @js.any(body)),
    (
      "headers",
      @js.from_entries([("Content-Type", @js.any("application/json"))]),
    ),
    ("signal", window["AbortSignal"]._call("timeout", [@js.any(5000)])),
  ])
  let pending : @js.Promise[@js.Any] = window
    ._call("fetch", [@js.any("/api/v1/events"), options])
    .cast()
  let response = pending.wait()
  let headers = response["headers"]
  if !response["ok"].cast() {
    return @js.from_entries([
      ("status", response["status"]),
      ("code", headers._call("get", [@js.any("X-OpenLepus-Code")])),
    ])
  }
  let reader = response["body"]._call("getReader", [])
  let decoder = @js.new(window["TextDecoder"], [])
  let mut text = ""
  while !text.contains("\n\n") {
    let reading : @js.Promise[@js.Any] = reader._call("read", []).cast()
    let part = reading.wait()
    if part["done"].cast() {
      break
    }
    text += decoder._call("decode", [part["value"]]).to_string()
  }
  ignore(reader._call("cancel", []))
  let snapshot = @js.json_parse(text.split("\n\n").to_array()[0][5:].to_owned())
  @js.from_entries([
    ("mime", headers._call("get", [@js.any("Content-Type")])),
    ("type", snapshot["type"]),
    ("revision", snapshot["revision"]),
    ("keys", window["Object"]._call("keys", [snapshot["data"]])),
  ])
}

///|
fn readers() -> Unit {
  expose("hostSnapshot", () => {
    @js.any(@js.from_async(() => request(["system.hostname"])))
  })
  expose("uptimeSnapshot", () => {
    @js.any(@js.from_async(() => request(["system.uptime"])))
  })
  expose("invalidSnapshot", () => {
    @js.any(@js.from_async(() => request(["system.hostname", "unknown"])))
  })
}

///|
fn cursor_aligned() -> @js.Any {
  fn number(v : @js.Any) -> Double {
    window["Number"]._invoke([v]).cast()
  }
  let cursor = element("#cursor")
  let plot = element("#plot")
  let x = number(cursor["dataset"]["x"])
  let y = number(cursor["dataset"]["y"])
  let style = window._call("getComputedStyle", [cursor, @js.any("::before")])
  let top : Double = window["parseFloat"]._invoke([style["top"]]).cast()
  @js.any(
    @js.is_null(plot._call("querySelector", [@js.any("[style]")])) &&
    cursor["dataset"]["side"].to_string() ==
    (if x > 50.0 { "left" } else { "right" }) &&
    (number(cursor["offsetLeft"]) - number(plot["clientWidth"]) * x / 100.0).abs() <=
    1.0 &&
    (top - number(cursor["clientHeight"]) * y / 100.0).abs() <= 1.0,
  )
}
