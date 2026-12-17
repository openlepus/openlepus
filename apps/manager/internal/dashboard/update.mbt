///|
async fn update(
  req : @http.RequestHeader,
  conn : @http.ServerConnection,
  address : @socket.Addr,
  action : @model.SystemAction,
  report : (@model.Maintenance) -> Unit,
) -> Unit {
  let content_type = match action {
    Confirm | Reset | Restart => "application/json"
    Install => "application/octet-stream"
  }
  guard local_origin(req, address) &&
    req.headers.get("Content-Type") == Some(content_type) else {
    return reply(req, conn, 403, LocalOnly)
  }
  let command : @firmware.Command = match action {
    Restart => {
      guard read_body(conn, limit=96) is Some(body) else {
        return reply(req, conn, 422, RestartInvalid)
      }
      let token = @model.RestartRequest::decode(@utf8.decode(body)) catch {
        _ => return reply(req, conn, 422, RestartInvalid)
      }
      Restart(token)
    }
    Reset => {
      let token = @utf8.encode(@model.reset_body())
      guard read_body(conn, limit=token.length()) == Some(token) else {
        return reply(req, conn, 422, ResetToken)
      }
      Reset
    }
    Confirm => Confirm
    Install => {
      let length = match req.headers.get("Content-Length") {
        Some(value) =>
          Some(@string.parse_int(value, radix=10)) catch {
            _ => None
          }
        None => None
      }
      Install(conn, length~)
    }
  }
  let log = activity(
    match action {
      Install => Update
      Confirm => SystemConfirm
      Restart => Restart
      Reset => Reset
    },
  )
  guard log.attempt(req, conn, UpdateFailed, () => {
      @firmware.execute(
        command,
        address=req.headers.get("X-Admin-Address"),
        record_saved=() => log.record(BootRecordSaved),
        report=stage => {
          report(stage)
          log.progress(stage)
        },
      )
    })
    is Some(result) else {
    return
  }
  match result {
    Restarting | Resetting => log.record(Restarting)
    Confirmed => log.record(Confirmed)
    _ => log.record(Rejected)
  }
  let (status, key) : (Int32, @ui.Message) = match result {
    Busy => (409, Busy)
    ControllerUnavailable => (503, ControllerUnavailable)
    StorageUnavailable => (503, StorageUnavailable)
    Unavailable => (403, LocalOnly)
    Conflict => (409, CheckTrial)
    Expired => (409, UpdateExpired)
    Confirmed => (202, UpdateConfirmed)
    WirelessPending => (409, WifiPending)
    Invalid => (422, UpdateInvalid)
    Restarting => (202, Restarting)
    Resetting => (202, Resetting)
  }
  reply(req, conn, status, key, operation=log.operation)
}
