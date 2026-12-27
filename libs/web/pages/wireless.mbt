///|
fn wireless_card(lang : @ui.Locale, summary~ : Bool, editor~ : Bool) -> Html {
  let form = @ui.wireless_trial
  let tools = []
  if summary {
    tools.push(el(Span, attrs=[Id(WifiState)], [Text(lang.text(Reading))]))
  }
  if editor {
    tools.push(
      editor_toggle(lang, form.editor, lang.text(form.toggle_label)).to_node(),
    )
  }
  let heading = if editor {
    network_heading(lang.text(Wireless), "wifi", editor=form.editor)
  } else {
    network_heading(lang.text(Wireless), "wifi")
  }
  let content = [
    el(Div, attrs=[Inline(@design.split_row)], [
      heading.to_node(),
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
        @view.form_grid([
          @view.text_input(WifiSsid, lang.text(Ssid)),
          @view.text_input(WifiPassword, lang.text(Password), password=true),
        ]),
        @view.checkbox(WifiEnabled, lang.text(EnableWifi)),
        @view.hint(lang.text(WifiInfo)),
      ]).to_node(),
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
