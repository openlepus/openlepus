///|
/// Share the manager's change gate with firmware writes and configuration.
/// Check the update state again after acquiring it; the outer HTTP check is
/// only an early rejection and cannot serialize concurrent requests.
async fn serialized_service_restart(
  intent : @service.RestartIntent,
) -> @restart.ClientResult {
  @router.with_change(
    @restart.ClientResult::Result(Busy),
    unavailable=NoOwner,
    () => {
      guard !@router.changes_blocked() else { return Result(Unavailable) }
      @restart.restart_observed(intent)
    },
  )
}

///|
async fn service_restart(
  call : @protocol.Call,
  lang : @ui.Locale,
  conn : &@io.BinaryReader,
  query~ : Bool = false,
  blocked~ : async () -> Bool = @router.changes_blocked,
  execute~ : async (@service.RestartIntent) -> @restart.ClientResult = serialized_service_restart,
) -> ResultBody {
  guard call.origin == "https://" + call.host && call.mime == "application/json" else {
    return message(lang, 403, SettingsOrigin)
  }
  guard query || !blocked() else { return message(lang, 409, UpdatePending) }
  guard read_body(conn, limit=512) is Some(body) else {
    return message(lang, 413, SettingsLarge)
  }
  let intent = @service.RestartIntent::decode(@utf8.decode(body)) catch {
    _ => return message(lang, 400, SettingsFormat)
  }
  if query {
    let outcome = @async.with_timeout_opt(12000, () => {
      for ;; {
        match @restart.worker_result(intent) {
          Unknown => @async.sleep(150)
          result => return result
        }
      }
      @restart.ClientResult::Unknown
    })
    return restart_reply(lang, outcome.unwrap_or(Unknown))
  }
  let result = execute(intent) catch {
    err if @async.is_being_cancelled() => raise err
    _ => @restart.ClientResult::Unknown
  }
  restart_reply(lang, result)
}

///|
fn restart_reply(
  lang : @ui.Locale,
  result : @restart.ClientResult,
) -> ResultBody {
  let (status, key) : (Int32, @ui.Message) = match result {
    Result(Finished(RestartSucceeded)) => (202, ServiceRestartDone)
    Result(Stale | Busy | Conflict | Unavailable) =>
      (409, ServiceRestartUnavailable)
    Result(Invalid) => (400, SettingsFormat)
    Result(Finished(RestartFailed)) | NoOwner =>
      (503, ServiceRestartUnavailable)
    Result(Accepted | Pending) | Unknown => (503, ServiceRestartUnknown)
  }
  message(lang, status, key)
}

///|
async fn service_restart_snapshot(lang : @ui.Locale) -> ResultBody {
  guard @restart.observe() is Some(snapshot) else {
    return message(lang, 503, ServiceRestartUnavailable)
  }
  let body = snapshot.encode() catch {
    _ => return message(lang, 503, ServiceRestartUnavailable)
  }
  asset("application/json", @utf8.encode(body))
}

///|
/// Issue a fresh id for a single reviewed operation. PID 1 still checks
/// the boot session, role generation and the change lease at admission.
async fn supervised_snapshot(
  lang : @ui.Locale,
  target : @service.RestartTarget,
) -> ResultBody {
  guard @restart.observe_supervisor() is Some(snapshot) else {
    return message(lang, 503, ServiceRestartUnavailable)
  }
  let selected = if target is Manager {
    snapshot.manager
  } else {
    snapshot.network
  }
  guard selected is Some(epoch) else {
    return message(lang, 503, ServiceRestartUnavailable)
  }
  let intent : @service.SupervisorRestartIntent = {
    owner: snapshot.owner,
    target,
    epoch,
    operation: @router.new_id(),
  }
  asset("application/json", @utf8.encode(intent.encode()))
}

///|
async fn submit_supervised(
  intent : @service.SupervisorRestartIntent,
  query : Bool,
) -> @restart.ClientResult {
  if query {
    return @restart.wait_supervised(intent)
  }
  @router.with_change(
    @restart.ClientResult::Result(Busy),
    unavailable=NoOwner,
    () => {
      guard !@router.changes_blocked() else { return Result(Unavailable) }
      @restart.supervisor_request(intent, query=false)
    },
  )
}

///|
async fn supervised_change(
  call : @protocol.Call,
  lang : @ui.Locale,
  conn : &@io.BinaryReader,
  target~ : @service.RestartTarget,
  query~ : Bool,
  execute~ : async (@service.SupervisorRestartIntent, Bool) -> @restart.ClientResult = submit_supervised,
) -> ResultBody {
  guard call.origin == "https://" + call.host && call.mime == "application/json" else {
    return message(lang, 403, SettingsOrigin)
  }
  guard read_body(conn, limit=512) is Some(body) else {
    return message(lang, 413, SettingsLarge)
  }
  let intent = @service.SupervisorRestartIntent::decode(@utf8.decode(body)) catch {
    _ => return message(lang, 400, SettingsFormat)
  }
  guard intent.target == target else {
    return message(lang, 400, SettingsFormat)
  }
  restart_reply(lang, execute(intent, query))
}
