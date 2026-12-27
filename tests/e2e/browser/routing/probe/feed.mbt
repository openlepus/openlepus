///|
/// Tap the same decoded chunks as the dashboard, before its callback
/// can replace the active selection. No second HTTP stream is opened.
fn watch(window : @js.Any) -> Unit {
  let mut generation = 0
  let wasm = window["WebAssembly"]
  let instantiate = wasm["instantiateStreaming"]._call("bind", [wasm])
  wasm["instantiateStreaming"] = @js.from_fn3(fn(
    source : @js.Any,
    imports : @js.Any,
    options : @js.Any,
  ) {
    let browser = imports["ui.http"]
    // Rescue shares the request probes but has no dashboard feed binding.
    if !@js.is_undefined(window["dashboardObservation"]) &&
      !@js.is_undefined(browser) &&
      !@js.is_undefined(browser["Request_stream"]) {
      let original = browser["Request_stream"]
      browser["Request_stream"] = @js.any(fn(
        request : @js.Any,
        body : @js.Any,
        timeout : @js.Any,
        accept : @js.Any,
        chunk : @js.Any,
        end : @js.Any,
      ) {
        generation += 1
        let key = window["performance"]["timeOrigin"].to_string() +
          "/" +
          generation.to_string()
        let history = !@js.is_undefined(
          @js.json_parse(body.to_string())["watch"],
        )
        fn publish(value : @js.Any) -> Unit {
          ignore(
            window._call("dashboardObservation", [
              @js.any(key),
              value,
              @js.any(history),
            ]),
          )
        }
        publish(@js.null())
        let leave = @js.from_fn0(() => publish(@js.any("")))
        ignore(window._call("addEventListener", [@js.any("pagehide"), leave]))
        let mut pending = ""
        let capture = @js.from_fn1(fn(text : String) {
          let parts = (pending + text).split("\n\n").to_array()
          pending = parts[parts.length() - 1].to_owned()
          for part in parts[:parts.length() - 1] {
            if part.has_prefix("data:") {
              publish(@js.any(part[5:].trim().to_owned()))
            }
          }
          chunk._invoke([@js.any(text)])
        })
        let handle = original._invoke([
          request, body, timeout, accept, capture, end,
        ])
        let release = handle["release"]._call("bind", [handle])
        let mut released = false
        handle["release"] = @js.from_fn0(() => {
          if !released {
            released = true
            ignore(
              window._call("removeEventListener", [@js.any("pagehide"), leave]),
            )
            publish(@js.any(""))
          }
          release._invoke([])
        })
        handle
      })
    }
    instantiate._invoke([source, imports, options])
  })
}

///|
/// Send from the dashboard origin so that the manager's Origin checks,
/// localization and response headers are exercised by the real browser.
fn install_post(window : @js.Any) -> Unit {
  window["serviceReview"] = @js.from_fn1(fn(name : String) {
    @js.from_async(async fn() {
      let response : @js.Promise[@js.Any] = window
        ._call("fetch", [
          @js.any("/api/v1/service/" + name),
          @js.from_entries([("cache", @js.any("no-store"))]),
        ])
        .cast()
      let r = response.wait()
      let body : @js.Promise[@js.Any] = r._call("json", []).cast()
      body.wait()
    })
  })
  window["routingPost"] = @js.from_fn1(fn(args : @js.Any) {
    @js.from_async(async fn() {
      let headers = @js.from_entries([
        (
          "Content-Type",
          if args["path"].to_string() == "update" {
            @js.any("application/octet-stream")
          } else {
            @js.any("application/json")
          },
        ),
        ("Accept-Language", args["lang"]),
      ])
      let options = @js.from_entries([
        ("method", @js.any("POST")),
        ("headers", headers),
        ("body", @js.any(@js.json_stringify(args["body"]))),
        ("signal", window["AbortSignal"]._call("timeout", [@js.any(10000)])),
      ])
      let promise : @js.Promise[@js.Any] = window
        ._call("fetch", [
          @js.any("/api/v1/" + args["path"].to_string()),
          options,
        ])
        .cast()
      let response = promise.wait()
      fn header(key : String) -> @js.Any {
        response["headers"]._call("get", [@js.any(key)])
      }
      if args["path"].to_string() is ("update" | "update/confirm") {
        let result : FixedArray[@js.Any] = [
          response["status"],
          header("X-OpenLepus-Operation"),
        ]
        return @js.any(result)
      }
      let params = header("X-OpenLepus-Params")
      let text : @js.Promise[String] = response._call("text", []).cast()
      let result : FixedArray[@js.Any] = [
        response["status"],
        header("X-OpenLepus-Code"),
        header("Content-Language"),
        if @js.is_null(params) {
          @js.null()
        } else {
          @js.json_parse(params.to_string())
        },
        @js.any(text.wait()),
      ]
      @js.any(result)
    })
  })
}
