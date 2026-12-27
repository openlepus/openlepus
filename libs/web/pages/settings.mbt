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
fn settings_card(lang : @ui.Locale) -> View {
  let form = @ui.wired_trial
  let fields : Array[View] = @ui.address_fields().map(field => {
    @view.text_input(Address(field), lang.text(field.label()), ltr=true)
  })
  @view.settings_panel([
    settings_heading(
      lang,
      form.editor,
      lang.text(Wired),
      "sliders-horizontal",
      toggle=lang.text(form.toggle_label),
    ),
    @view.reading(Pool, placeholder="—"),
    @panels.dhcp_status(),
    trial_panel(lang, form, [
      @view.hint(lang.text(WiredInfo)),
      @view.checkbox(SetDhcp, lang.text(WanDhcp)),
      @view.form_grid(fields),
      @view.checkbox(SetHttp, lang.text(AllowHttp)),
      @panels.reservations(lang),
      @view.from_node(setup_instructions(lang)),
    ]),
  ])
}
