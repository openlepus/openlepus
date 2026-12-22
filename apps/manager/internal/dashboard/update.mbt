///|
async fn update(
  call : @protocol.Call,
  lang : @ui.Locale,
  conn : &@io.BinaryReader,
  action : @model.SystemAction,
  report : (@model.Maintenance) -> Unit,
) -> ResultBody {
  let content_type = match action {
    Confirm | Reset | Restart => "application/json"
    Install => "application/octet-stream"
  }
  guard call.origin == "https://" + call.host && call.mime == content_type else {
    return message(lang, 403, LocalOnly)
  }
  let command : @firmware.Command = match action {
    Restart => {
      guard read_body(conn, limit=96) is Some(body) else {
        return message(lang, 422, RestartInvalid)
      }
      let token = @model.RestartRequest::decode(@utf8.decode(body)) catch {
        _ => return message(lang, 422, RestartInvalid)
      }
      Restart(token)
    }
    Reset if @router.direct_tf() => {
      guard read_body(conn, limit=96) is Some(body) else {
        return message(lang, 422, ResetToken)
      }
      let request = @model.decode_tf_reset(@utf8.decode(body)) catch {
        _ => return message(lang, 422, ResetToken)
      }
      TfReset(request)
    }
    Reset => {
      let token = @utf8.encode(@model.reset_body())
      guard read_body(conn, limit=token.length()) == Some(token) else {
        return message(lang, 422, ResetToken)
      }
      Reset
    }
    Confirm => Confirm
    Install => Install(conn, length=Some(call.length))
  }
  let receipt = @operations.update(command, address=Some(call.address), report~)
  receipt_body(lang, receipt)
}
