///|
/// No pipelining. A short upload raises instead of terminating a successful
/// read. Reaching the advertised length acts as EOF for the firmware reader.
priv struct Body {
  stream : @socket.Tcp
  controller : @io.BinaryReaderController
  mut left : Int32
}

///|
impl @io.BinaryReaderImpl for Body with fn name(_) {
  "management body"
}

///|
impl @io.BinaryReaderImpl for Body with fn get_controller(self) {
  self.controller
}

///|
impl @io.BinaryReaderImpl for Body with fn raw_read_impl(
  self,
  buf,
  offset~,
  max_len~,
) {
  if self.left == 0 {
    return 0
  }
  let n = self.stream.read_into(
    buf.mut_view(start=offset, end=offset + self.left.min(max_len)),
  )
  guard n > 0 else { fail("short management body") }
  self.left -= n
  n
}

///|
impl @io.BinaryReader for Body

///|
async fn run_router(
  assets : Assets,
  sample : async () -> @model.SystemStatus,
) -> Unit {
  let hub = new_hub(sample)
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => hub.run())
    group.spawn_bg(https)
    group.spawn_bg(no_wait=true, () => {
      while true {
        @async.sleep(200)
        expire(hub)
      }
    })
    @channel.serve(stream => {
      let call = @async.with_timeout(@protocol.HEAD_MS, () => {
        let prefix = stream.read_exactly(@protocol.PREFIX)
        @protocol.Call::decode(
          prefix + stream.read_exactly(@protocol.packet_size(prefix)),
        )
      })
      let lang : @ui.Locale = if call.english { En } else { ZhCN }
      let result = match call.kind {
        Change =>
          submit(
            call,
            lang,
            {
              stream,
              left: call.length,
              controller: @io.BinaryReaderController(),
            },
            hub,
          )
        Read => page(assets, sample, call.target, lang)
        Observe | Poll =>
          if call.origin != "https://" + call.host ||
            call.mime != "application/json" {
            message(lang, 403, LocalOnly)
          } else {
            let body : Body = {
              stream,
              left: call.length,
              controller: @io.BinaryReaderController(),
            }
            match selection(body) {
              None => invalid_selection()
              Some(choice) if call.kind is Observe =>
                return observe(stream, hub, choice)
              Some(choice) => batch(hub, choice, lang)
            }
          }
      }
      @async.with_timeout(@protocol.RESPONSE_MS, () => {
        stream.write(result.head.encode())
        stream.write(result.body)
      })
    })
  })
}
