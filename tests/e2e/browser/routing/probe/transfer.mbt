///|
/// Hook one browser operation and restore the original method before
/// forwarding the call with its receiver and arguments intact.
fn intercept(
  object : @js.Any,
  key : String,
  hook : (@js.Any, @js.Any, @js.Any) -> @js.Any,
) -> Unit {
  let apply = @js.from_fn3(fn(
    original : @js.Any,
    receiver : @js.Any,
    args : @js.Any,
  ) {
    object[key] = original
    hook(original, receiver, args)
  })
  object[key] = @js.new(@js.global_this()["Proxy"], [
    object[key],
    @js.from_entries([("apply", apply)]),
  ])
}

///|
fn install_transfer(window : @js.Any) -> Unit {
  window["holdPreview"] = @js.from_fn0(() => {
    intercept(window["Blob"]["prototype"], "arrayBuffer", (
      original,
      receiver,
      args,
    ) => {
      let ready : @js.PromiseResolvers[Unit] = @js.Promise::withResolvers()
      window["finishPreview"] = @js.from_fn0(() => (ready.resolve)(()))
      @js.any(
        @js.from_async(async fn() {
          ready.promise.wait()
          let result : @js.Promise[@js.Any] = original
            ._call("apply", [receiver, args])
            .cast()
          result.wait()
        }),
      )
    })
  })
  window["watchUpload"] = @js.from_fn0(() => {
    let prototype = window["XMLHttpRequest"]["prototype"]
    let send = prototype["send"]
    let result : @js.PromiseResolvers[@js.Any] = @js.Promise::withResolvers()
    let mut started = false
    window["finishUpload"] = @js.from_fn0(() => {
      if !started {
        prototype["send"] = send
        @js.null()
      } else {
        @js.any(result.promise)
      }
    })
    intercept(prototype, "send", (original, receiver, args) => {
      started = true
      let done = @js.from_fn0(() => {
        let values : FixedArray[@js.Any] = [
          receiver["status"],
          receiver["responseText"],
        ]
        (result.resolve)(@js.any(values))
      })
      ignore(receiver._call("addEventListener", [@js.any("loadend"), done]))
      original._call("apply", [receiver, args])
    })
  })
  window["watchWrites"] = @js.from_fn1(fn(id : String) {
    let node = window["document"]._call("getElementById", [@js.any(id)])
    let values = @js.new(window["Array"], [])
    window["deviceWrites"] = values
    let capture = @js.from_fn0(() => {
      let text = node["textContent"]
      let pattern = @js.new(window["RegExp"], [@js.any("([0-9]+)%")])
      let found = pattern._call("exec", [text])
      if !@js.is_null(found) {
        ignore(values._call("push", [window["Number"]._invoke([found["1"]])]))
      }
    })
    let observer = @js.new(window["MutationObserver"], [capture])
    ignore(
      observer._call("observe", [
        node,
        @js.json_parse(
          "{\"subtree\":true,\"childList\":true,\"characterData\":true}",
        ),
      ]),
    )
  })
}
