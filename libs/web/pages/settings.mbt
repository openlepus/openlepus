///|
/// Setup is an entry point to the existing wired editor. It has no second
/// draft, submit button, timer or subscription.
fn setup_prompt(lang : @ui.Locale) -> Html {
  el(
    Section,
    attrs=[
      Id(Setup),
      Inline(@design.split_row),
      DataState("idle"),
      AriaLabelledby([Heading("setup")]),
    ],
    [
      el(Div, [
        el(H2, attrs=[Id(Heading("setup"))], [
          icon("shield-check"),
          Text(lang.text(Setup)),
        ]),
        el(Span, attrs=[Id(SetupAddress), Dir("ltr")], []),
      ]),
      el(
        Button,
        attrs=[
          Id(SetupEdit),
          Type("button"),
          AriaControls(Panel(Wired)),
          Disabled,
        ],
        [Text(lang.text(SetupEdit))],
      ),
    ],
  )
}

///|
fn setup_instructions(lang : @ui.Locale) -> Html {
  el(Div, attrs=[Id(SetupGuide), DataState("idle")], [
    el(P, attrs=[Class("setup-ready")], [Text(lang.text(SetupGuide))]),
    el(P, attrs=[Class("setup-review")], [Text(lang.text(SetupReview))]),
    el(Div, attrs=[Id(SetupReconnect), DataState("idle"), Role("status")], [
      el(P, attrs=[Id(SetupRoute)], []),
      el(A, attrs=[Id(SetupNext), Dir("ltr")], []),
      el(P, [Text(lang.text(SetupFallback))]),
      el(A, attrs=[Id(SetupFallback), Dir("ltr")], []),
    ]),
  ])
}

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
  el(Div, attrs=[Inline(@design.card), Inline(@design.settings_panel)], [
    el(Div, attrs=[Inline(@design.split_row)], [
      network_heading(
        lang.text(Wired),
        "sliders-horizontal",
        editor=form.editor,
      ),
      editor_toggle(lang, form.editor, lang.text(form.toggle_label)),
    ]),
    el(Span, attrs=[Id(Pool)], [Text("—")]),
    @panels.dhcp_status(),
    trial_panel(lang, form, [
      el(Span, [Text(lang.text(WiredInfo))]),
      el(Label, [
        Void(Input, [Type("checkbox"), Id(SetDhcp)]),
        Text(lang.text(WanDhcp)),
      ]),
      el(Div, attrs=[Inline(@design.form_grid)], fields),
      el(Label, [
        Void(Input, [Type("checkbox"), Id(SetHttp)]),
        Text(lang.text(AllowHttp)),
      ]),
      @panels.reservations(lang),
      setup_instructions(lang),
    ]),
  ])
}
