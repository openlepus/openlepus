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
