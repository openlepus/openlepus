///|
let server_revision : Ref[String] = Ref("")

///|
fn report_revision(revision : String) -> Unit {
  if server_revision.val == revision {
    return
  }
  server_revision.val = revision
  let meta = @browser.select("meta[name=ui-revision]")
  if meta.exists() && !revision.is_empty() {
    @browser.select(".ui-revision").toggle_attr(
      "hidden",
      meta.attr("content") == revision,
    )
  }
}

///|
let broadcast : Ref[(@model.Values?) -> Unit] = Ref(_ => ())

///|
/// The read-only HTTP demo can exhaust Chrome's per-origin connection pool.
/// Elect one reader per identical selection. Only share complete, freshly
/// received values. Device control and history remain private to their page.
fn share(id : Int32, body : String, start : () -> Unit) -> Unit {
  let window = @js.global_this()
  let locks = window["navigator"]["locks"]
  if window["location"]["protocol"].to_string() != "http:" ||
    topics.contains(Network) ||
    @js.is_undefined(locks) ||
    @js.is_undefined(window["Promise"]["withResolvers"]) ||
    @js.is_undefined(window["BroadcastChannel"]) {
    return start()
  }
  let name = "openlepus-feed:" + body
  let channel = @js.new(window["BroadcastChannel"], [@js.any(name)])
  let mut closed = false
  let mut owner = false
  let hold : @js.PromiseResolvers[Unit] = @js.Promise::withResolvers()
  feed_scope.on_clear(() => {
    closed = true
    if owner {
      broadcast.val = _ => ()
      ignore(channel._call("postMessage", [@js.null()]))
    }
    ignore(channel._call("close", []))
    hold.resolve(())
  })
  let mut revision = 0UL
  channel["onmessage"] = @js.from_fn1(fn(event : @js.Any) {
    guard !closed && !owner else { return }
    let data = event["data"]
    if @js.is_null(data) {
      client().ended(id, false)
      return
    }
    guard data.to_string().split_once("\n") is Some((version, payload)) else {
      return
    }
    let frame = @model.decode_frame(payload.to_owned()) catch { _ => return }
    report_revision(version.to_owned())
    let message = match frame {
      Snapshot(_, values) => {
        revision += 1UL
        @model.Frame::Snapshot(revision, values)
      }
      Unavailable => @model.Frame::Unavailable
      _ => return
    }
    client().chunk(id, "data: " + message.encode() + "\n\n")
  })
  ignore(
    locks._call("request", [
      @js.any(name),
      @js.from_entries([("ifAvailable", @js.any(true))]),
      @js.from_fn1(fn(lock : @js.Any) {
        if !closed && !@js.is_null(lock) {
          owner = true
          broadcast.val = sample => {
            let frame : @model.Frame = match sample {
              Some(values) => Snapshot(1UL, values)
              None => Unavailable
            }
            ignore(
              channel._call("postMessage", [
                @js.any(server_revision.val + "\n" + frame.encode()),
              ]),
            )
          }
          start()
          return hold.promise.to_any()
        }
        @js.undefined()
      }),
    ]),
  )
}
