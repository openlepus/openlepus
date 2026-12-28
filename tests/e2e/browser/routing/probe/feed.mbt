///|
/// Tap the same decoded chunks as the dashboard, before its callback
/// can replace the active selection. No second HTTP stream is opened.
fn watch(window : @js.Any) -> Unit {
  let mut generation = 0
  let fetch = window["fetch"]._call("bind", [window])
  window["fetch"] = @js.from_fn2(fn(path : @js.Any, options : @js.Any) {
    let result = fetch._invoke([path, options])
    guard path.to_string().has_suffix("/api/v1/events") &&
      !@js.is_undefined(window["dashboardObservation"]) else {
      return result
    }
    let response : @js.Promise[@js.Any] = result.cast()
    let body = options["body"]
    generation += 1
    let key = window["performance"]["timeOrigin"].to_string() +
      "/" +
      generation.to_string()
    let history = !@js.is_undefined(@js.json_parse(body.to_string())["watch"])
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
    let mut closed = false
    let leave = @js.from_fn0(() => {
      if !closed {
        closed = true
        publish(@js.any(""))
      }
    })
    let opts = @js.from_entries([
      ("once", @js.any(true)),
      ("signal", options["signal"]),
    ])
    ignore(window._call("addEventListener", [@js.any("pagehide"), leave, opts]))
    ignore(
      options["signal"]._call("addEventListener", [@js.any("abort"), leave]),
    )
    let mut pending = ""
    @js.any(
      @js.from_async(async fn() {
        let res = response.wait()
        let stream = res["body"]
        guard res["ok"].cast() && !@js.is_null(stream) else { return res }
        let open = stream["getReader"]._call("bind", [stream])
        stream["getReader"] = @js.from_fn0(() => {
          let reader = open._invoke([])
          let read = reader["read"]._call("bind", [reader])
          let decoder = window["Reflect"]._call("construct", [
            window["TextDecoder"],
            @js.any(([] : Array[String])),
          ])
          reader["read"] = @js.from_fn0(() => {
            @js.from_async(async fn() {
              let next : @js.Promise[@js.Any] = read._invoke([]).cast()
              let part = next.wait()
              guard !part["done"].cast() else { return part }
              let text = decoder
                ._call("decode", [
                  part["value"],
                  @js.from_entries([("stream", @js.any(true))]),
                ])
                .to_string()
              let parts = (pending + text).split("\n\n").to_array()
              pending = parts[parts.length() - 1].to_owned()
              for part in parts[:parts.length() - 1] {
                if part.has_prefix("data:") {
                  publish(@js.any(part[5:].trim().to_owned()))
                }
              }
              part
            })
          })
          reader
        })
        res
      }),
    )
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
