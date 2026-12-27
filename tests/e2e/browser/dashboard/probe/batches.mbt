///|
/// Observe the decoded input of one Wasm reader. A replacement request must
/// never satisfy a pending snapshot from an earlier batch.
fn watch_batches(guest~ : Bool = false) -> Unit {
  let wasm = window["WebAssembly"]
  let instantiate = wasm["instantiateStreaming"]._call("bind", [wasm])
  let mut snapshot = @js.null()
  let mut updates = 0
  let mut snapshots = 0
  if guest {
    expose("guestSnapshot", () => snapshot)
    expose("guestUpdates", () => @js.any(updates))
    expose("guestSnapshots", () => @js.any(snapshots))
  }
  let mut generation = 0
  let mut target = 0
  let mut revision = @js.null()
  expose("nextBatchStarted", () => {
    if target == 0 {
      target = generation + 1
    }
    @js.any(generation >= target)
  })
  expose("nextSnapshot", () => revision)
  wasm["instantiateStreaming"] = @js.from_fn3(fn(
    source : @js.Any,
    imports : @js.Any,
    options : @js.Any,
  ) {
    let browser = imports["ui.http"]
    let observe = browser["Request_stream"]
    browser["Request_stream"] = @js.any(fn(
      request : @js.Any,
      body : @js.Any,
      timeout : @js.Any,
      accept : @js.Any,
      chunk : @js.Any,
      end : @js.Any,
    ) {
      generation += 1
      let current = generation
      let mut pending = ""
      let capture = @js.from_fn1(fn(text : String) {
        if (guest && current == generation) ||
          (current == target && @js.is_null(revision)) {
          let frames = (pending + text).split("\n\n").to_array()
          pending = frames[frames.length() - 1].to_owned()
          for frame in frames[:frames.length() - 1] {
            if frame.has_prefix("data:") {
              let payload = @js.json_parse(frame[5:].trim().to_owned())
              if payload["type"].to_string() == "snapshot" {
                revision = payload["revision"]
                if guest {
                  snapshots += 1
                  snapshot = payload["data"]
                }
              }
              if guest &&
                payload["type"].to_string() is ("update" | "snapshot") &&
                !@js.is_undefined(payload["data"]["system.uptime"]) {
                updates += 1
              }
            }
          }
        }
        chunk._invoke([@js.any(text)])
      })
      observe._invoke([request, body, timeout, accept, capture, end])
    })
    instantiate._invoke([source, imports, options])
  })
}
