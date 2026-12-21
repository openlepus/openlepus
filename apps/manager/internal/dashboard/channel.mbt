///|
/// No pipelining. A short upload raises instead of terminating a successful
/// read. Reaching the advertised length acts as EOF for the firmware reader.
priv struct Body {
  stream : @raw_fd.RawFdStream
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
        let call = @async.with_timeout(@protocol.HEAD_MS, () => {
          let prefix = stream.read_exactly(@protocol.PREFIX)
          @protocol.Call::decode(
            prefix + stream.read_exactly(@protocol.packet_size(prefix)),
          )
        })
        @channel.check(stream, call.address)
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
          Read if call.target == @rescue.LINUX_MEDIA_PATH =>
            @router.with_change(
              message(lang, 409, Busy),
              unavailable=message(lang, 503, DiskUnavailable),
              () => media_sample(lang, @media_probe.installed),
            )
          Read if @model.ProcSource::from_target(call.target) is Some(source) =>
            asset(
              "application/json",
              @utf8.encode(@json.to_json(@procfiles.sample(source)).stringify()),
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
          Change => {
            let body : Body = {
              stream,
              left: call.length,
              controller: @io.BinaryReaderController(),
            }
            if call.target == @probe.PATH {
              network_probe(call, lang, body, diagnostic_busy)
            } else {
              submit(call, lang, body, hub)
            }
          }
        }
        @async.with_timeout(@protocol.RESPONSE_MS, () => {
          stream.write(result.head.encode())
          stream.write(result.body)
        })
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
  body : Body,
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
      guard @router.slot() is Some(_) else { return message(lang, 405, Method) }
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
