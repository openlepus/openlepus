///|
fn wireless_card(lang : @ui.Locale, summary~ : Bool, editor~ : Bool) -> View {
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
    el(Div, attrs=[Class("ui-split-row"), Inline(@design.split_row)], [
      heading,
      el(
        Div,
        attrs=[
          Class("ui-split-row"),
          Inline(@design.split_row),
          Class("radio-meta"),
        ],
        tools,
      ),
    ]),
  ]
  if summary {
    content.append([
      el(Strong, attrs=[Id(WifiName), Dir("auto")], []),
      el(Span, attrs=[Id(WifiClients)], []),
      el(
        Span,
        attrs=[Id(WifiWhen), Class("ui-evidence"), Inline(evidence_style)],
        [],
      ),
    ])
  }
  if editor {
    content.push(
      trial_panel(lang, form, [
        form_grid([
          text_input(WifiSsid, lang.text(Ssid)),
          text_input(WifiPassword, lang.text(Password), password=true),
        ]),
        checkbox(WifiEnabled, lang.text(EnableWifi)),
        hint(lang.text(WifiInfo)),
      ]),
    )
  }
  el(
    Div,
    attrs=[
      Class("ui-card"),
      Inline(@design.card),
      Class("ui-settings-panel"),
      Inline(@design.settings_panel),
      Class("wireless"),
    ],
    content,
  )
}
