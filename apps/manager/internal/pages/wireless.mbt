///|
fn wireless_card(lang : @ui.Locale) -> Html {
  let form = @ui.wireless_trial
  div("card ports leases settings wireless", [
    div("row", [
      network_heading(
        lang.text(Wireless),
        "M2 8Q12 -1 22 8 M5.5 12Q12 6 18.5 12 M9 16Q12 13 15 16 M12 20h.01",
      ),
      div("row radio-meta", [
        el(Span, attrs=[Id(WifiState)], [Text(lang.text(Reading))]),
        editor_toggle(lang, form.editor, lang.text(form.toggle_label)),
      ]),
    ]),
    el(Strong, attrs=[Id(WifiName)], [Text("—")]),
    el(Span, attrs=[Id(WifiClients)], [Text(lang.text(NoClients))]),
    trial_panel(lang, form, [
      div("fields", [
        el(Label, [
          Text(lang.text(Ssid)),
          Void(Input, [Type("text"), Id(WifiSsid)]),
        ]),
        el(Label, [
          Text(lang.text(Password)),
          Void(Input, [Type("password"), Id(WifiPassword)]),
        ]),
      ]),
      el(Label, [
        Void(Input, [Type("checkbox"), Id(WifiEnabled)]),
        Text(lang.text(EnableWifi)),
      ]),
      el(Span, [Text(lang.text(WifiInfo))]),
    ]),
  ])
}
