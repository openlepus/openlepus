///|
fn locale(req : @http.RequestHeader) -> @ui.Locale {
  @ui.negotiate(
    req.headers.get("Accept-Language").unwrap_or(""),
    cookie=req.headers.get("Cookie").unwrap_or(""),
  )
}

///|
fn message(
  lang : @ui.Locale,
  status : Int32,
  key : @ui.Message,
  operation~ : String? = None,
) -> ResultBody {
  let body = @utf8.encode(lang.text(key))
  let head = @protocol.Answer::new(
    status,
    body.length(),
    mime="text/plain; charset=utf-8",
    lang=lang.tag(),
    code=key.code(),
    params=@json.ToJson::to_json(key.params()).stringify(),
    operation=operation.unwrap_or(""),
  )
  { head, body, }
}

///|
const MAX_SETTINGS_BYTES = 2048

///|
// Allow 32 MAC and IPv4 pairs in a complete wired plan.
const MAX_WIRED_BYTES = 4096

///|
const REQUEST_TIMEOUT_MS = 4000

///|
async fn read_body(conn : &@io.BinaryReader, limit~ : Int32) -> Bytes? {
  @async.with_timeout(REQUEST_TIMEOUT_MS, () => {
    let buf = @buffer.Buffer()
    while conn.read() is Some(chunk) {
      guard chunk.length() <= limit - buf.length() else { return None }
      buf.write_bytesview(chunk)
    }
    Some(buf.to_bytes())
  })
}

///|
fn decode_change(
  body : String,
  kind : @model.NetworkKind,
  action : @model.TrialAction,
) -> @router.Change raise {
  match (kind, action) {
    (Wired, Apply) => Wired(@model.Settings::decode(body))
    (Wireless, Apply) => Wireless(@model.WirelessSettings::decode(body))
    (_, Confirm) => {
      let ack = @model.Confirmation::decode(body) catch {
        _ => {
          // Earlier clients sent just a deadline. A missing identifier
          // always yields an expired trial after the normal write gate.
          let deadline = @string.parse_int(body, radix=10)
          guard deadline.to_string() == body else { fail("invalid deadline") }
          { trial_id: "", deadline, }
        }
      }
      Confirm(kind, ack)
    }
  }
}

///|
async fn configuration(
  call : @protocol.Call,
  lang : @ui.Locale,
  conn : &@io.BinaryReader,
  kind : @model.NetworkKind,
  action : @model.TrialAction,
  changed : () -> Unit,
) -> ResultBody {
  guard call.origin == "https://" + call.host && call.mime == "application/json" else {
    return message(lang, 403, SettingsOrigin)
  }
  let limit = match (kind, action) {
    (Wired, Apply) => MAX_WIRED_BYTES
    _ => MAX_SETTINGS_BYTES
  }
  guard read_body(conn, limit~) is Some(data) else {
    return message(lang, 413, SettingsLarge)
  }
  let change = decode_change(@utf8.decode(data), kind, action) catch {
    _ =>
      return match (kind, action) {
        (_, Confirm) => message(lang, 409, TrialExpired)
        (Wired, Apply) => message(lang, 400, SettingsFormat)
        (Wireless, Apply) => message(lang, 400, WifiFormat)
      }
  }
  let receipt = @operations.configure(
    change,
    address=Some(call.address),
    changed~,
  )
  receipt_body(lang, receipt)
}

///|
fn response(decision : @operations.Decision) -> (Int32, @ui.Message) {
  match decision {
    Accepted(key) => (202, key)
    Confirmed => (202, UpdateConfirmed)
    Restarting => (202, Restarting)
    Resetting => (202, Resetting)
    Forbidden => (403, LocalOnly)
    Conflict(key) => (409, key)
    Invalid(key) => (422, key)
    Unavailable(key) => (503, key)
    Failed(key) => (500, key)
  }
}

///|
fn receipt_body(lang : @ui.Locale, receipt : @operations.Receipt) -> ResultBody {
  let (status, key) = response(receipt.decision)
  message(lang, status, key, operation=receipt.operation)
}
