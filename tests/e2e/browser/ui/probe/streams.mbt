///|
let pending : Array[@js.Any] = []

///|
fn stream_action(op : String, arg : @js.Any) -> @js.Any {
  match op {
    "hold" => win["holdStreams"] = @js.any(true)
    "pending" => return @js.any(pending.length() == value(arg).to_int())
    "releaseOlder" | "releaseLast" => {
      let stop = if op == "releaseLast" {
        pending.length()
      } else {
        pending.length() - 1
      }
      let start = if op == "releaseLast" { stop - 1 } else { 0 }
      for i in start..<stop {
        ignore(pending[i]._call("call", [@js.null()]))
      }
    }
    "splitMedia" => win["splitMedia"] = @js.any(true)
    _ => @js.throw_error("unknown stream action " + op)
  }
  @js.null()
}

///|
fn split_media(response : @js.Any) -> @js.Any {
  if !response["url"].to_string().has_suffix("/diagnostics/media") ||
    !@js.equal(response["ok"], @js.any(true)) {
    return response
  }
  response
  ._call("arrayBuffer", [])
  ._call("then", [
    @js.from_fn1(fn(buffer : @js.Any) {
      let bytes = @js.new(win["Uint8Array"], [buffer])
      let source = @js.new_object()
      source["start"] = @js.from_fn1(fn(controller : @js.Any) {
        ignore(
          controller._call("enqueue", [
            bytes._call("slice", [@js.any(0), @js.any(10)]),
          ]),
        )
        ignore(
          controller._call("enqueue", [bytes._call("slice", [@js.any(10)])]),
        )
        ignore(controller._call("close", []))
      })
      @js.new(win["Response"], [@js.new(win["ReadableStream"], [source])])
    }),
  ])
}

///|
fn admit(response : @js.Any) -> @js.Any {
  if !@js.equal(win["holdStreams"], @js.any(true)) {
    return response
  }
  @js.new(win["Promise"], [
    @js.from_fn2(fn(resolve : @js.Any, _reject : @js.Any) {
      pending.push(
        @js.from_fn0(() => resolve._call("call", [@js.null(), response])),
      )
    }),
  ])
}
