///|
fn enqueue(controller : @js.Any, data : String) -> Unit {
  let encoder = @js.new(window["TextEncoder"], [])
  ignore(
    controller._call("enqueue", [encoder._call("encode", [@js.any(data)])]),
  )
}

///|
/// Only observation fetches are intercepted. The live path passes the exact
/// options and abort signal to Chrome's fetch implementation.
fn faults() -> Unit {
  let fetch = window["fetch"]._call("bind", [window])
  let nav = window["performance"]._call("getEntriesByType", [
    @js.any("navigation"),
  ])
  let mut mode = if nav._get_by_index(0)["type"].to_string() == "reload" {
    "live"
  } else {
    "initial"
  }
  let requests = @js.new_array()
  let mut active = 0
  let mut peak = 0
  let mut last_stream = 0.0
  let mut stalled = false
  let mut interrupt : (() -> Unit)? = None
  let mut initial : @js.Any? = None
  expose("observationTrace", () => {
    @js.from_entries([("requests", requests), ("peak", @js.any(peak))])
  })
  expose("silenceExpired", () => {
    @js.any(stalled && last_stream > 0 && now() - last_stream >= 4500)
  })
  for name in ["live", "invalid", "silent"] {
    ignore(
      doc._call("addEventListener", [
        @js.any("probe-" + name),
        @js.from_fn0(() => {
          mode = name
          if name != "live" && interrupt is Some(stop) {
            stop()
          }
          if name == "live" && initial is Some(controller) {
            ignore(controller._call("close", []))
            initial = None
          }
        }),
      ]),
    )
  }
  window["fetch"] = @js.from_fn2(fn(path : @js.Any, options : @js.Any) {
    if path.to_string() != "/api/v1/events" {
      return fetch._invoke([path, options])
    }
    ignore(
      requests._call("push", [@js.json_parse(options["body"].to_string())]),
    )
    active += 1
    if active > peak {
      peak = active
    }
    let healthy = mode == "live"
    let signal = options["signal"]
    let mut stream : @js.Any? = None
    ignore(
      signal._call("addEventListener", [
        @js.any("abort"),
        @js.from_fn0(() => {
          active -= 1
          if healthy {
            last_stream = now()
          }
          if stream is Some(controller) {
            ignore(controller._call("error", [signal["reason"]]))
          }
        }),
        @js.from_entries([("once", @js.any(true))]),
      ]),
    )
    if healthy {
      let stop = @js.new(window["AbortController"], [])
      interrupt = Some(() => ignore(stop._call("abort", [])))
      options["signal"] = window["AbortSignal"]._call("any", [
        @js.any(([signal, stop["signal"]] : FixedArray[@js.Any])),
      ])
      return fetch._invoke([path, options])
    }
    let source = @js.from_entries([
      (
        "start",
        @js.from_fn1(fn(controller : @js.Any) {
          stream = Some(controller)
          match mode {
            "initial" => {
              enqueue(controller, "data: {\"type\":\"unavailable\"}\n\n")
              initial = Some(controller)
            }
            "invalid" =>
              enqueue(
                controller, "data: {\"type\":\"snapshot\",\"revision\":\"1\",\"data\":{\"system.hostname\":\"bad\",\"system.uptime\":\"1_0\"}}\n\n",
              )
            _ => stalled = true
          }
        }),
      ),
    ])
    let headers = @js.from_entries([
      ("Content-Type", @js.any("text/event-stream")),
    ])
    let response = @js.new(window["Response"], [
      @js.new(window["ReadableStream"], [source]),
      @js.from_entries([("headers", headers)]),
    ])
    window["Promise"]._call("resolve", [response])
  })
  let clipboard = @js.from_entries([
    (
      "writeText",
      @js.from_fn1(fn(value : String) {
        if value == element("#hostname")["textContent"].to_string() {
          window["Promise"]._call("resolve", [])
        } else {
          window["Promise"]._call("reject", [
            @js.any("unexpected clipboard value"),
          ])
        }
      }),
    ),
  ])
  ignore(
    @object.Object::defineProperty(
      window["navigator"],
      "clipboard",
      value=clipboard,
    ),
  )
}
