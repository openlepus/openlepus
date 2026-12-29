///|
using @management {
  type ResultBody,
  type Assets,
  message,
  read_body,
  page,
  guest_assets,
  asset,
  load_assets,
  selection,
  invalid_selection,
}

///|
async fn run_router(
  assets : Assets,
  sample : async () -> @model.SystemStatus,
) -> Unit {
  let hub = new_hub(sample)
  let revision = @artifacts.revision(assets.html)
  let diagnostic_busy = Ref(false)
  if @router.restarting() {
    hub.publish_maintenance(Restarting)
  }
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => hub.run())
    group.spawn_bg(no_wait=true, @operations.serve_history)
    group.spawn_bg(no_wait=true, () => forward_network_events(hub))
    @channel.serve(
      stream => {
        let call = @management.accept(stream)
        let lang : @ui.Locale = if call.english { En } else { ZhCN }
        let result = match call.kind {
          Read if @model.NetworkTable::from_target(call.target) is Some(table) =>
            match
              diagnostic_snapshot(diagnostic_busy, () => {
                @netlink.observe_table(table).encode()
              }) {
              Some(body) => asset("application/json", @utf8.encode(body))
              None => message(lang, 503, Unavailable)
            }
          Read if call.target == @model.FILESYSTEMS_PATH =>
            asset(
              "application/json",
              @utf8.encode(@json.to_json(@filesystems.snapshot()).stringify()),
            )
          Read if call.target == @model.LISTENERS_PATH =>
            match
              diagnostic_snapshot(diagnostic_busy, () => {
                @listeners.listening_sockets().encode()
              }) {
              Some(body) => asset("application/json", @utf8.encode(body))
              None => message(lang, 503, Unavailable)
            }
          Read if call.target == @model.PROCESSES_PATH =>
            match
              process_snapshot(diagnostic_busy, @processes.collect_processes) {
              Some(body) => asset("application/json", @utf8.encode(body))
              None => message(lang, 503, Unavailable)
            }
          Read if call.target == @model.AdminAction::ServiceRestart.path() =>
            service_restart_snapshot(lang)
          Read if call.target == @model.AdminAction::ManagerRestart.path() =>
            supervised_snapshot(lang, Manager)
          Read if call.target == @model.AdminAction::NetworkRestart.path() =>
            supervised_snapshot(lang, Network)
          Read if call.target == @rescue.READY_PATH &&
            call.origin == "https://rescue.local" =>
            asset(@protocol.EVENT_STREAM, b"data: ready\n\n")
          Read if call.target == @rescue.LINUX_MEDIA_PATH =>
            @router.with_change(
              message(lang, 409, Busy),
              unavailable=message(lang, 503, DiskUnavailable),
              () => media_sample(lang, @media_probe.installed),
            )
          Read if call.target == @model.PROC_PREFIX + @model.KERNEL_KEY =>
            match
              diagnostic_snapshot(diagnostic_busy, () => {
                @json.to_json(@procfiles.kernel_summary()).stringify()
              }) {
              Some(body) => asset("application/json", @utf8.encode(body))
              None => message(lang, 503, Unavailable)
            }
          Read if @model.ProcSource::from_target(call.target) is Some(source) =>
            asset(
              "application/json",
              @utf8.encode(@json.to_json(@procfiles.sample(source)).stringify()),
            )
          Read => page(assets, sample, call.target, lang, gzip=call.gzip)
          Observe =>
            return @management.events(stream, call, hub, lang, revision)
          Change => {
            let body = @management.request_body(stream, call)
            if call.target == @probe.PATH {
              network_probe(call, lang, body, diagnostic_busy)
            } else {
              submit(call, lang, body, hub)
            }
          }
        }
        @management.respond(stream, result)
      },
      ready=() => {
        // The Unix listener is now bound. A delayed peer must not prevent
        // other clients from reaching this manager.
        for attempt in 0..<4 {
          if @restart.notify_supervisor_ready() {
            return
          }
          if attempt < 3 {
            @async.sleep(100)
          }
        }
      },
    )
  })
}

///|
async fn submit(
  call : @protocol.Call,
  lang : @ui.Locale,
  body : &@io.BinaryReader,
  hub : @feed.Hub,
) -> ResultBody {
  guard @routes.dashboard(Post, call.target) is Submit &&
    @model.AdminAction::parse(call.target) is Some(action) else {
    return message(lang, 405, Method)
  }
  match action {
    ManagerRestart | ManagerResult | NetworkRestart | NetworkResult =>
      supervised_change(
        call,
        lang,
        body,
        target=if action is (NetworkRestart | NetworkResult) {
          Network
        } else {
          Manager
        },
        query=action is (ManagerResult | NetworkResult),
      ) catch {
        err if @async.is_being_cancelled() => raise err
        _ => message(lang, 503, ServiceRestartUnknown)
      }
    ServiceRestart | ServiceResult =>
      service_restart(call, lang, body, query=action is ServiceResult) catch {
        err if @async.is_being_cancelled() => raise err
        _ => message(lang, 503, ServiceRestartUnknown)
      }
    System(operation) => {
      guard @router.slot() is Some(_) ||
        (@router.direct_tf() && operation is (Restart | Reset)) else {
        return message(lang, 405, Method)
      }
      update(call, lang, body, operation, stage => {
        hub.publish_maintenance(stage)
      }) catch {
        err if @async.is_being_cancelled() => raise err
        _ => message(lang, 500, UpdateFailed)
      }
    }
    Configure(kind, operation) => {
      if @router.changes_blocked() {
        return message(lang, 409, UpdatePending)
      }
      configuration(call, lang, body, kind, operation, () => {
        hub.network_changed()
      }) catch {
        err if @async.is_being_cancelled() => raise err
        _ => message(lang, 500, SettingsFailed)
      }
    }
  }
}
