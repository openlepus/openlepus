///|
fn wireless_card(lang : @model.Locale) -> Html {
  div("card ports leases settings wireless", [
    div("row", [
      network_heading(
        lang.text("wireless"),
        "M2 8Q12 -1 22 8 M5.5 12Q12 6 18.5 12 M9 16Q12 13 15 16 M12 20h.01",
      ),
      div("row radio-meta", [
        el(Span, attrs=[Id("wifi-state")], [Text(lang.text("reading"))]),
        editor_toggle(lang, "wifi", lang.text("wifi_settings")),
      ]),
    ]),
    el(Strong, attrs=[Id("wifi-name")], [Text("—")]),
    el(Span, attrs=[Id("wifi-clients")], [Text(lang.text("no_clients"))]),
    el(Div, attrs=[Id("wifi-editor"), Class("editor")], [
      div("fields", [
        el(Label, [
          Text(lang.text("ssid")),
          Void(Input, [Type("text"), Id("wifi-ssid")]),
        ]),
        el(Label, [
          Text(lang.text("password")),
          Void(Input, [Type("password"), Id("wifi-password")]),
        ]),
      ]),
      el(Label, [
        Void(Input, [Type("checkbox"), Id("wifi-enabled")]),
        Text(lang.text("enable_wifi")),
      ]),
      el(Span, [Text(lang.text("wifi_info"))]),
      div("actions", [
        el(Button, attrs=[Id("wifi-apply"), Type("button")], [
          Text(lang.text("wifi_apply")),
        ]),
        el(Button, attrs=[Id("wifi-confirm"), Type("button")], [
          Text(lang.text("confirm")),
        ]),
        el(Span, attrs=[Role("status"), Id("wifi-result")], []),
      ]),
    ]),
  ])
}

///|
async fn configure_wireless(
  req : @http.RequestHeader,
  conn : @http.ServerConnection,
  body : String,
  confirm : Bool,
) -> Unit {
  let status = @model.WirelessStatus::decode(@fs.read_text("/run/wifi/status")) catch {
    _ => return reply(req, conn, 503, "wifi_unavailable")
  }
  if confirm {
    guard status.deadline > 0 && body == status.deadline.to_string() else {
      return reply(req, conn, 409, "trial_expired")
    }
    @fs.write_text("/run/wifi/confirm.tmp", body, permission=0o600)
    @fs.rename("/run/wifi/confirm.tmp", "/run/wifi/confirm")
    return reply(req, conn, 202, "saving")
  }
  guard status.deadline == 0 && !@fs.exists("/run/wifi/request") else {
    return reply(req, conn, 409, "trial_pending")
  }
  let settings = @model.WirelessSettings::decode(body) catch {
    _ => return reply(req, conn, 400, "wifi_format")
  }
  if settings.problem() is Some(error) {
    return reply(req, conn, 422, error)
  }
  @fs.write_text("/run/wifi/request.tmp", settings.encode(), permission=0o600)
  @fs.rename("/run/wifi/request.tmp", "/run/wifi/request")
  reply(req, conn, 202, "wifi_applying")
}
