///|
async fn active_settings() -> (Int32, @model.Settings) {
  let data = @fs.read_text("/run/active")
  (
    @string.parse_int(data.before("\n").unwrap(), radix=10),
    @model.Settings::decode(data.after("\n").unwrap().to_owned()),
  )
}

///|
fn locale(req : @http.RequestHeader) -> @model.Locale {
  @model.negotiate(
    req.headers.get("Accept-Language").unwrap_or(""),
    cookie=req.headers.get("Cookie").unwrap_or(""),
  )
}

///|
async fn reply(
  req : @http.RequestHeader,
  conn : @http.ServerConnection,
  code : Int32,
  key : String,
  params~ : Map[String, String] = {},
) -> Unit {
  let lang = locale(req)
  let headers : Map[@http.CaseInsensitiveString, String] = {
    "Content-Type": "text/plain; charset=utf-8",
    "Content-Language": lang.tag(),
    "Cache-Control": "no-store",
    "Vary": "Cookie, Accept-Language",
    "X-OpenLepus-Code": key,
    "X-OpenLepus-Params": @json.ToJson::to_json(params).stringify(),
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
  conn.text.write(lang.text(key, params~))
}

///|
let writing : Ref[Bool] = { val: false, }

///|
async fn configuration(
  req : @http.RequestHeader,
  conn : @http.ServerConnection,
  address : @socket.Addr,
) -> Unit {
  guard local_origin(req, address) &&
    req.headers.get("Content-Type") == Some("application/json") else {
    return reply(req, conn, 403, "settings_origin")
  }
  let data : String? = @async.with_timeout(4000, () => {
    let buf = @buffer.Buffer()
    while conn.read() is Some(chunk) {
      guard buf.length() + chunk.length() <= 2048 else { return None }
      buf.write_bytesview(chunk)
    }
    Some(@utf8.decode(buf.to_bytes()))
  })
  guard data is Some(body) else {
    return reply(req, conn, 413, "settings_large")
  }
  guard !writing.val else { return reply(req, conn, 409, "settings_busy") }
  writing.val = true
  defer {
    writing.val = false
  }
  let (deadline, active) = active_settings()
  guard req.headers.get("X-Admin-Address") == Some(active.lan) else {
    return reply(req, conn, 409, "reconnect")
  }
  if req.path == "/api/v1/wireless" || req.path == "/api/v1/wireless/confirm" {
    return configure_wireless(
      req,
      conn,
      body,
      req.path == "/api/v1/wireless/confirm",
    )
  }
  if req.path == "/api/v1/confirm" {
    guard deadline > 0 && body == deadline.to_string() else {
      return reply(req, conn, 409, "trial_expired")
    }
    @fs.write_text("/run/confirm.tmp", active.lan + " " + body)
    @fs.rename("/run/confirm.tmp", "/run/confirm")
    return reply(req, conn, 202, "saving")
  }
  guard deadline == 0 && !@fs.exists("/run/trial") else {
    return reply(req, conn, 409, "trial_pending")
  }
  let s = @model.Settings::decode(body) catch {
    _ => return reply(req, conn, 400, "settings_format")
  }
  if s.problem() is Some(error) {
    return reply(req, conn, 422, error)
  }
  for line in @fs.read_lines("/run/leases") {
    if line.split(" ").to_array() is [_, _, ip, ..] && ip == s.lan {
      return reply(req, conn, 422, "lease_conflict")
    }
  }
  @fs.write_text("/run/trial.tmp", s.encode())
  @fs.rename("/run/trial.tmp", "/run/trial")
  reply(req, conn, 202, "switching", params={
    "address": s.lan,
    "seconds": "30",
  })
}

///|
fn settings_card(lang : @model.Locale) -> Html {
  let fields : Array[Html] = []
  for
    (name, label) in [
      ("wan", lang.text("wan_ip")),
      ("gateway", lang.text("gateway")),
      ("lan", lang.text("lan_ip")),
      ("first", lang.text("pool_start")),
      ("last", lang.text("pool_end")),
    ] {
    fields.push(
      el(Label, [Text(label), Void(Input, [Type("text"), Id("set-" + name)])]),
    )
  }
  div("card ports leases settings", [
    div("row", [
      network_heading(
        lang.text("wired"),
        "M3 7h4m4 0h10 M3 17h10m4 0h4 M7 5h4v4H7z M13 15h4v4h-4z",
      ),
      editor_toggle(lang, "wired", lang.text("wired_settings")),
    ]),
    el(Div, attrs=[Id("wired-editor"), Class("editor")], [
      el(Span, [Text(lang.text("wired_info"))]),
      div("fields", fields),
      el(Label, [
        Void(Input, [Type("checkbox"), Id("set-http")]),
        Text(lang.text("allow_http")),
      ]),
      div("actions", [
        el(Button, attrs=[Id("apply"), Type("button")], [
          Text(lang.text("apply")),
        ]),
        el(Button, attrs=[Id("confirm"), Type("button")], [
          Text(lang.text("confirm")),
        ]),
        el(Span, attrs=[Role("status"), Id("result")], []),
      ]),
    ]),
  ])
}
