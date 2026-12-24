///|
/// Replace only the event stream. The real Wasm dashboard reads each
/// frame through fetch, including cancellation and admission failures.
fn main {
  win["inspectElement"] = @js.from_fn2(inspect_element)
  win["inspectDocument"] = @js.from_fn2(inspect_document)
  let fetch = win["fetch"]
  let mut first = true
  win["fetch"] = @js.from_fn2(fn(input : @js.Any, opts : @js.Any) {
    if input.to_string() != "/api/v1/events" {
      let result = fetch._call("call", [win, input, opts])
      if @js.equal(win["splitMedia"], @js.any(true)) {
        return result._call("then", [@js.from_fn1(split_media)])
      }
      return result
    }
    let signal = opts["signal"]
    let selection = win._call("selectReadings", [
      @js.json_parse(opts["body"].to_string()),
      @js.any(first),
    ])
    first = false
    let result = selection._call("then", [
      @js.from_fn1(fn(reply : @js.Any) {
        ignore(signal._call("throwIfAborted", []))
        let headers = @js.new_object()
        let init = @js.from_entries([("headers", headers)])
        if !@js.is_undefined(reply["status"]) {
          init["status"] = reply["status"]
          headers["X-OpenLepus-Code"] = reply["code"]
          return @js.new(win["Response"], [@js.null(), init])
        }
        headers["Content-Type"] = @js.any("text/event-stream")
        let source = @js.new_object()
        source["start"] = @js.from_fn1(fn(controller : @js.Any) {
          fn send(frame : @js.Any) -> Unit {
            if @js.is_nullish(frame) {
              ignore(controller._call("close", []))
            } else {
              let text = "data: " + @js.json_stringify(frame) + "\n\n"
              let bytes = @js.new(win["TextEncoder"], [])._call("encode", [
                @js.any(text),
              ])
              ignore(controller._call("enqueue", [bytes]))
            }
          }
          win["emitEvent"] = @js.from_fn1(send)
          ignore(
            signal._call("addEventListener", [
              @js.any("abort"),
              @js.from_fn0(() => controller._call("error", [signal["reason"]])),
              @js.json_parse("{\"once\":true}"),
            ]),
          )
          if !@js.is_nullish(reply["frame"]) {
            send(reply["frame"])
          }
        })
        @js.new(win["Response"], [
          @js.new(win["ReadableStream"], [source]),
          init,
        ])
      }),
    ])
    result._call("then", [@js.from_fn1(admit)])
  })

  ignore(
    doc._call("addEventListener", [
      @js.any("readystatechange"),
      @js.from_fn0(fn() {
        if doc["readyState"].to_string() == "interactive" &&
          @js.equal(win["radioOnly"], @js.any(true)) {
          fn find(selector : String) -> @js.Any {
            doc._call("querySelector", [@js.any(selector)])
          }
          ignore(
            find(".dashboard")._call("replaceChildren", [find(".wireless")]),
          )
          for selector in ["#wifi-toggle", "#wifi-editor"] {
            ignore(find(selector)._call("remove", []))
          }
        }
      }),
    ]),
  )
}
