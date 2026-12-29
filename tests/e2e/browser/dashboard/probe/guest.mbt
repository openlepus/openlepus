///|
/// Count decoded snapshots and updates in the guest document.
fn watch_guest() -> Unit {
  let mut snapshot = @js.null()
  let mut updates = 0
  let mut snapshots = 0
  expose("guestSnapshot", () => snapshot)
  expose("guestUpdates", () => @js.any(updates))
  expose("guestSnapshots", () => @js.any(snapshots))
  let mut generation = 0
  let fetch = window["fetch"]._call("bind", [window])
  window["fetch"] = @js.from_fn2(fn(path : @js.Any, options : @js.Any) {
    let result = fetch._invoke([path, options])
    guard path.to_string().has_suffix("/api/v1/events") else { return result }
    let response : @js.Promise[@js.Any] = result.cast()
    generation += 1
    let current = generation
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
              if current == generation {
                let frames = (pending + text).split("\n\n").to_array()
                pending = frames[frames.length() - 1].to_owned()
                for frame in frames[:frames.length() - 1] {
                  if frame.has_prefix("data:") {
                    let payload = @js.json_parse(frame[5:].trim().to_owned())
                    if payload["type"].to_string() == "snapshot" {
                      snapshots += 1
                      snapshot = payload["data"]
                    }
                    if payload["type"].to_string() is ("update" | "snapshot") &&
                      !@js.is_undefined(payload["data"]["system.uptime"]) {
                      updates += 1
                    }
                  }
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
