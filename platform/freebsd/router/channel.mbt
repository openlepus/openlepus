///|
async fn run_router(
  assets : Assets,
  sample : async () -> @model.SystemStatus,
) -> Unit {
  let hub = new_hub(sample)
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => hub.run())
    @channel.serve(stream => {
      let call = @async.with_timeout(@protocol.HEAD_MS, () => {
        let prefix = stream.read_exactly(@protocol.PREFIX)
        @protocol.Call::decode(
          prefix + stream.read_exactly(@protocol.packet_size(prefix)),
        )
      })
      @channel.check(stream, call.address)
      let lang : @ui.Locale = if call.english { En } else { ZhCN }
      let result = match call.kind {
        Change => relay_change(stream, call, hub)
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
