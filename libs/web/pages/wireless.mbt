///|
fn wireless_card(lang : @ui.Locale, summary~ : Bool, editor~ : Bool) -> Html {
  let form = @ui.wireless_trial
  let tools = []
  if summary {
    tools.push(el(Span, attrs=[Id(WifiState)], [Text(lang.text(Reading))]))
  }
  if editor {
    tools.push(editor_toggle(lang, form.editor, lang.text(form.toggle_label)))
  }
  let heading = if editor {
    network_heading(lang.text(Wireless), "wifi", editor=form.editor)
  } else {
    network_heading(lang.text(Wireless), "wifi")
  }
  let content = [
    el(Div, attrs=[Inline(@design.split_row)], [
      heading,
      el(Div, attrs=[Inline(@design.split_row), Class("radio-meta")], tools),
    ]),
  ]
  if summary {
    content.append([
      el(Strong, attrs=[Id(WifiName), Dir("auto")], []),
      el(Span, attrs=[Id(WifiClients)], []),
      el(Span, attrs=[Id(WifiWhen), Inline(evidence_style)], []),
    ])
  }
  if editor {
    content.push(
      trial_panel(lang, form, [
        el(Div, attrs=[Inline(@design.form_grid)], [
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
    )
  }
  el(
    Div,
    attrs=[
      Inline(@design.card),
      Inline(@design.settings_panel),
      Class("wireless"),
    ],
    content,
  )
}
