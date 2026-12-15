///|
fn settings_card(lang : @ui.Locale) -> Html {
  let form = @ui.wired_trial
  let fields = @ui.address_fields().map(field => {
    let attrs : Array[Attr] = match field {
      Wan | WanPrefix | Gateway | Resolver => [Class("wan-static")]
      Lan | LanPrefix | First | Last => []
    }
    el(Label, attrs~, [
      Text(lang.text(field.label())),
      Void(Input, [Type("text"), Id(Address(field)), Dir("ltr")]),
    ])
  })
  div("card settings", [
    div("row", [
      network_heading(
        lang.text(Wired),
        "sliders-horizontal",
        editor=form.editor,
      ),
      editor_toggle(lang, form.editor, lang.text(form.toggle_label)),
    ]),
    el(Span, attrs=[Id(Pool)], [Text("—")]),
    trial_panel(lang, form, [
      el(Span, [Text(lang.text(WiredInfo))]),
      el(Label, [
        Void(Input, [Type("checkbox"), Id(SetDhcp)]),
        Text(lang.text(WanDhcp)),
      ]),
      div("fields", fields),
      el(Label, [
        Void(Input, [Type("checkbox"), Id(SetHttp)]),
        Text(lang.text(AllowHttp)),
      ]),
    ]),
  ])
}
