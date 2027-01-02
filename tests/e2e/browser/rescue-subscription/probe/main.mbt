///|
fn main {
  let window = @js.global_this()
  hold_response(window)
  window["uploadInFlight"] = @js.from_fn0(() => {
    let progress = window["document"]._call("getElementById", [
      @js.any("upload-progress"),
    ])
    let fraction : Double = progress["value"].cast()
    fraction > 0.0 && fraction < 1.0
  })
}

///|
/// Hold the actual response until the scope has released its callbacks.
fn hold_response(window : @js.Any) -> Unit {
  let fetch = window["fetch"]._call("bind", [window])
  let mut held = false
  window["responseHeld"] = @js.from_fn0(() => held)
  window["fetch"] = @js.from_fn2(fn(path : @js.Any, options : @js.Any) {
    if path.to_string() != "/pending" {
      return fetch._invoke([path, options])
    }
    let response : @js.Promise[@js.Any] = fetch._invoke([path, options]).cast()
    @js.any(
      @js.from_async(async fn() {
        let result = response.wait()
        let gate : @js.PromiseResolvers[Unit] = @js.Promise::withResolvers()
        window["deliverResponse"] = @js.from_fn0(() => {
          (gate.resolve)(())
          options["signal"]["aborted"]
        })
        held = true
        gate.promise.wait()
        result
      }),
    )
  })
}
