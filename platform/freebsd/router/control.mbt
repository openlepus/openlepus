///|
extern "C" fn identity(role : Int32) -> Unit = "role_id"

///|
extern "C" fn drop() -> Int32 = "drop_priv"

///|
extern "C" fn uptime_seconds() -> Int64 = "router_uptime"

///|
extern "C" fn process_id() -> Int32 = "getpid"

///|
fn checkpoint(stage : Int32) -> Unit {
  let n = lan_read()
  eprintln("STAGE \{stage} t=\{uptime_seconds()} n=\{n} pid=\{process_id()}")
}

///|
async fn trial_status() -> @model.Confirmation? {
  @async.with_timeout(1500, () => {
    let s = @channel.connect()
    defer s.close()
    s.write(b"S")
    Some(@model.Confirmation::decode(@utf8.decode(s.read_all())))
  }) catch {
    err if @async.is_being_cancelled() => raise err
    _ => None
  }
}

///|
async fn relay_change(
  s : @raw_fd.RawFdStream,
  call : @protocol.Call,
  hub : @feed.Hub,
) -> ResultBody {
  @async.with_timeout(4500, () => {
    guard call.length >= 0 && call.length <= 4096 else {
      return message(ZhCN, 413, SettingsLarge)
    }
    let body = s.read_exactly(call.length)
    let ctrl = @channel.connect()
    defer ctrl.close()
    ctrl.write(b"C" + call.encode() + body)
    let p = ctrl.read_exactly(@protocol.PREFIX)
    let head = @protocol.Answer::decode(
      p + ctrl.read_exactly(@protocol.packet_size(p)),
    )
    let body = ctrl.read_exactly(head.length)
    hub.network_changed()
    { head, body, }
  })
}

///|
async fn controller() -> Unit {
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      while true {
        @async.sleep(100)
        expire()
        if queued.val is Some(n) && trial.val is Confirmed(_) {
          @async.sleep(700)

          if lan_set(n) == 0 {
            trial.val = trial.val.begin(
              n,
              deadline=now() + 30,
              trial_id=nonce().to_string(),
            )
            checkpoint(2)
          } else {
            // Keep retrying recovery if the network could only be partly applied.
            trial.val = trial.val.begin(
              n,
              deadline=now(),
              trial_id=nonce().to_string(),
            )
            expire()
          }
          queued.val = None
        }
      }
    })
    @channel.serve(s => {
      @async.with_timeout(5000, () => {
        match s.read_exactly(1) {
          b"S" => {
            let (_, deadline) = trial.val.status()
            let info : @model.Confirmation = {
              trial_id: trial.val.id().unwrap_or(""),
              deadline,
            }
            s.write(@utf8.encode(info.encode()))
          }
          b"C" => {
            let p = s.read_exactly(@protocol.PREFIX)
            let call = @protocol.Call::decode(
              p + s.read_exactly(@protocol.packet_size(p)),
            )
            guard call.kind is Change && call.length <= 4096 else {
              fail("invalid request")
            }
            let lang : @ui.Locale = if call.english { En } else { ZhCN }
            let reply = submit(call, lang, @management.request_body(s, call))
            s.write(reply.head.encode() + reply.body)
            checkpoint(1)
          }
          _ => fail("invalid opcode")
        }
      })
    })
  })
}
