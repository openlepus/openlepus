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

///|
/// Exercise the browser's actual request path, including synchronous send
/// interception and an upload with animation frames suppressed.
fn install_requests(window : @js.Any) -> Unit {
  window["watchWithoutFrames"] = @js.from_fn0(() => {
    window["requestAnimationFrame"] = @js.from_fn0(() => 0)
    window._call("watchUpload", [])
  })
  window["sendFixture"] = @js.from_fn1(fn(path : String) {
    ignore(window._call("watchUpload", []))
    let request = @js.new(window["XMLHttpRequest"], [])
    ignore(request._call("open", [@js.any("POST"), @js.any(path)]))
    request._call("send", [@js.any("fixture")])
  })
  fn post(path : String, media : String, body : String) -> @js.Any {
    let options = @js.from_entries([
      ("method", @js.any("POST")),
      ("headers", @js.from_entries([("Content-Type", @js.any(media))])),
      ("body", @js.any(body)),
    ])
    window
    ._call("fetch", [@js.any(path), options])
    ._call("then", [@js.from_fn1(fn(r : @js.Any) { r["status"] })])
  }
  window["invalidUpdate"] = @js.from_fn0(() => {
    post("/api/v1/update", "application/octet-stream", "bad")
  })
  window["blockedConfig"] = @js.from_fn0(() => {
    post("/api/v1/config", "application/json", "{}")
  })
  window["rescueAssets"] = @js.from_fn0(() => {
    let requests = @js.new(window["Array"], [])
    for path in ["/mark.webp", "/transfer.js", "/recovery.wasm"] {
      let request = @js.from_async(async fn() {
        let pending : @js.Promise[@js.Any] = window
          ._call("fetch", [@js.any(path)])
          .cast()
        let response = pending.wait()
        if !@js.equal(response["ok"], @js.any(true)) {
          return false
        }
        let body : @js.Promise[@js.Any] = response
          ._call("arrayBuffer", [])
          .cast()
        let length : Int32 = body.wait()["byteLength"].cast()
        length > 0
      })
      ignore(requests._call("push", [@js.any(request)]))
    }
    window["Promise"]._call("all", [requests])
  })
  window["reloadDocument"] = @js.from_fn0(() => {
    @js.from_async(async fn() {
      let opts = @js.from_entries([("cache", @js.any("no-store"))])
      let pending : @js.Promise[@js.Any] = window
        ._call("fetch", [window["location"]["href"], opts])
        .cast()
      let r = pending.wait()
      if !@js.equal(r["status"], @js.any(200)) {
        return false
      }
      let text : @js.Promise[String] = r._call("text", []).cast()
      text.wait().contains("</html>")
    })
  })
}
