///|
/// Observe the decoded input of one Wasm reader. A replacement request must
/// never satisfy a pending snapshot from an earlier batch.
fn watch_batches() -> Unit {
  let wasm = window["WebAssembly"]
  let instantiate = wasm["instantiateStreaming"]._call("bind", [wasm])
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
    let browser = imports["browser"]
    let observe = browser["observe"]
    browser["observe"] = @js.any(fn(
      path : @js.Any,
      id : @js.Any,
      body : @js.Any,
      chunk : @js.Any,
      end : @js.Any,
    ) {
      generation += 1
      let current = generation
      let mut pending = ""
      let capture = @js.from_fn2(fn(seq : @js.Any, text : String) {
        if current == target && @js.is_null(revision) {
          let frames = (pending + text).split("\n\n").to_array()
          pending = frames[frames.length() - 1].to_owned()
          for frame in frames[:frames.length() - 1] {
            if frame.has_prefix("data:") {
              let payload = @js.json_parse(frame[5:].trim().to_owned())
              if payload["type"].to_string() == "snapshot" {
                revision = payload["revision"]
              }
            }
          }
        }
        chunk._invoke([seq, @js.any(text)])
      })
      observe._invoke([path, id, body, capture, end])
    })
    instantiate._invoke([source, imports, options])
  })
}
