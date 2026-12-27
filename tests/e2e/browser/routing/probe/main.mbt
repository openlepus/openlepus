///|
/// Hold the acknowledgement body until both observers have seen commit.
/// Leave the actual HTTP transfer and all unrelated requests untouched.
fn main {
  let window = @js.global_this()
  watch(window)
  install_transfer(window)
  install_requests(window)
  install_observations(window)
  install_lease_watch(window)
  window["activityScroll"] = @js.from_fn1(fn(reset : Bool) {
    let list = window["document"]._call("getElementById", [
      @js.any("activity-rows"),
    ])
    if reset {
      list["scrollTop"] = @js.any(64)
    }
    list["scrollTop"]
  })
  install_post(window)
  let doc = window["document"]
  let delay : @js.PromiseResolvers[Unit] = @js.Promise::withResolvers()
  ignore(
    doc._call("addEventListener", [
      @js.any("release-ack"),
      @js.from_fn0(() => (delay.resolve)(())),
    ]),
  )
  ignore(
    doc._call("addEventListener", [
      @js.any("hold-ack"),
      @js.from_fn0(() => {
        let fetch = window["fetch"]._call("bind", [window])
        window["fetch"] = @js.from_fn2(fn(path : @js.Any, options : @js.Any) {
          let result : @js.Promise[@js.Any] = fetch
            ._invoke([path, options])
            .cast()
          @js.from_async(async fn() {
            let response = result.wait()
            if response["url"].to_string().has_suffix("/wireless/confirm") {
              window["fetch"] = fetch
              let copy = response._call("clone", [])
              let body : @js.Promise[String] = copy._call("text", []).cast()
              window["ackBody"] = @js.any(body.wait())
              let stream = response["body"]
              let get_reader = stream["getReader"]._call("bind", [stream])
              stream["getReader"] = @js.from_fn0(() => {
                let reader = get_reader._invoke([])
                let read = reader["read"]._call("bind", [reader])
                reader["read"] = @js.from_fn0(() => {
                  @js.from_async(async fn() {
                    delay.promise.wait()
                    window["ackRead"] = @js.any(true)
                    let next : @js.Promise[@js.Any] = read._invoke([]).cast()
                    next.wait()
                  })
                })
                reader
              })
            }
            response
          })
        })
      }),
    ]),
  )
}
