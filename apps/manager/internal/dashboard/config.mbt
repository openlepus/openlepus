///|
fn locale(req : @http.RequestHeader) -> @ui.Locale {
  @ui.negotiate(
    req.headers.get("Accept-Language").unwrap_or(""),
    cookie=req.headers.get("Cookie").unwrap_or(""),
  )
}

///|
async fn reply(
  req : @http.RequestHeader,
  conn : @http.ServerConnection,
  code : Int32,
  key : @ui.Message,
  operation~ : String? = None,
) -> Unit {
  let lang = locale(req)
  let headers : Map[@http.CaseInsensitiveString, String] = {
    "Content-Type": "text/plain; charset=utf-8",
    "Content-Language": lang.tag(),
    "Cache-Control": "no-store",
    "Vary": "Cookie, Accept-Language",
    "X-OpenLepus-Code": key.code(),
    "X-OpenLepus-Params": @json.ToJson::to_json(key.params()).stringify(),
  }
  if operation is Some(id) {
    headers["X-OpenLepus-Operation"] = id
  }
  if code == 405 {
    headers["Allow"] = "GET"
  }
  conn.send_response(
    code,
    if code == 202 {
      "Accepted"
    } else {
      "Request rejected"
    },
    extra_headers=headers,
  )
  conn.text.write(lang.text(key))
}

///|
const MAX_SETTINGS_BYTES = 2048

///|
// Allow 32 MAC and IPv4 pairs in a complete wired plan.
const MAX_WIRED_BYTES = 4096

///|
const REQUEST_TIMEOUT_MS = 4000

///|
async fn read_body(conn : @http.ServerConnection, limit~ : Int32) -> Bytes? {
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
  req : @http.RequestHeader,
  conn : @http.ServerConnection,
  address : @socket.Addr,
  kind : @model.NetworkKind,
  action : @model.TrialAction,
  changed : () -> Unit,
) -> Unit {
  guard local_origin(req, address) &&
    req.headers.get("Content-Type") == Some("application/json") else {
    return reply(req, conn, 403, SettingsOrigin)
  }
  let limit = match (kind, action) {
    (Wired, Apply) => MAX_WIRED_BYTES
    _ => MAX_SETTINGS_BYTES
  }
  guard read_body(conn, limit~) is Some(data) else {
    return reply(req, conn, 413, SettingsLarge)
  }
  let change = decode_change(@utf8.decode(data), kind, action) catch {
    _ =>
      return match (kind, action) {
        (_, Confirm) => reply(req, conn, 409, TrialExpired)
        (Wired, Apply) => reply(req, conn, 400, SettingsFormat)
        (Wireless, Apply) => reply(req, conn, 400, WifiFormat)
      }
  }
  let log = activity(
    match kind {
      Wired => Wired
      Wireless => Wireless
    },
  )
  guard log.attempt(req, conn, SettingsFailed, () => {
      @router.configure(
        change,
        address=req.headers.get("X-Admin-Address"),
        operation=log.operation,
        changed~,
      )
    })
    is Some(outcome) else {
    return
  }
  let (status, key) : (Int32, @ui.Message) = match outcome {
    Busy => (409, SettingsBusy)
    ControllerUnavailable => (503, ControllerUnavailable)
    StorageUnavailable => (503, StorageUnavailable)
    Updating => (409, UpdatePending)
    Reconnect => (409, Reconnect)
    Expired => (409, TrialExpired)
    Pending => (409, TrialPending)
    WirelessUnavailable => (503, WifiUnavailable)
    Invalid(problem) => (422, Problem(problem))
    LeaseConflict => (422, LeaseConflict)
    Saving => (202, Saving)
    WirelessApplying => (202, WifiApplying)
    Switching(lan) =>
      (
        202,
        Switching(address=lan, seconds=@model.NETWORK_TRIAL_SECONDS.to_string()),
      )
  }
  log.record(if status == 202 { Accepted } else { Rejected })
  reply(req, conn, status, key, operation=log.operation)
}
