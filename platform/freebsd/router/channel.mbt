///|
using @management {
  type ResultBody,
  type Assets,
  message,
  read_body,
  page,
  guest_assets,
}

///|
async fn run_router(
  assets : Assets,
  sample : async () -> @model.SystemStatus,
) -> Unit {
  let hub = new_hub(sample)
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => hub.run())
    @channel.serve(stream => {
      let call = @management.accept(stream)
      let lang : @ui.Locale = if call.english { En } else { ZhCN }
      let result = match call.kind {
        Change => relay_change(stream, call, hub)
        Read => page(assets, sample, call.target, lang)
        Observe | Poll => return @management.events(stream, call, hub, lang)
      }
      @management.respond(stream, result)
    })
  })
}
