///|
fn settings_card(lang : @ui.Locale) -> Html {
  let form = @ui.wired_trial
  let fields = @ui.address_fields().map(field => {
    el(Label, [
      Text(lang.text(field.label())),
      Void(Input, [Type("text"), Id(Address(field))]),
    ])
  })
  div("card ports leases settings", [
    div("row", [
      network_heading(
        lang.text(Wired),
        "M3 7h4m4 0h10 M3 17h10m4 0h4 M7 5h4v4H7z M13 15h4v4h-4z",
      ),
      editor_toggle(lang, form.editor, lang.text(form.toggle_label)),
    ]),
    trial_panel(lang, form, [
      el(Span, [Text(lang.text(WiredInfo))]),
      div("fields", fields),
      el(Label, [
        Void(Input, [Type("checkbox"), Id(SetHttp)]),
        Text(lang.text(AllowHttp)),
      ]),
    ]),
  ])
}
