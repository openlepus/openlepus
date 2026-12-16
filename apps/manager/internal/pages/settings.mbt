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
    el(Div, attrs=[Id(DhcpStatus), DataState("absent")], [
      el(Span, attrs=[Id(DhcpPool)], []),
      el(Span, attrs=[Id(LeaseStorage)], []),
      el(Span, attrs=[Id(PoolConflict)], []),
      el(Span, attrs=[Id(PoolEmpty)], []),
    ]),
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
      reservations(lang),
    ]),
  ])
}

///|
fn reservations(lang : @ui.Locale) -> Html {
  el(Div, attrs=[Id(Reservations), DataState("absent")], [
    el(Strong, [Text(lang.text(Reservations))]),
    el(Span, attrs=[Id(ReservationHint)], [Text(lang.text(ReservationHelp))]),
    el(Ul, attrs=[Id(ReservationList)], []),
    el(Template, attrs=[Id(ReservationRow)], [
      el(Li, [
        div("fields", [
          el(Label, [
            Text(lang.text(ReservationMac)),
            Void(Input, [Type("text"), Dir("ltr")]),
          ]),
          el(Label, [
            Text(lang.text(ReservationIp)),
            Void(Input, [Type("text"), Dir("ltr")]),
          ]),
        ]),
        el(Button, attrs=[Type("button")], [Text(lang.text(RemoveReservation))]),
      ]),
    ]),
    el(Button, attrs=[Id(AddReservation), Type("button"), Disabled], [
      Text(lang.text(AddReservation)),
    ]),
  ])
}
