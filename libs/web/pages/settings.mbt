///|
/// Setup is an entry point to the existing wired editor. It has no second
/// draft, submit button, timer or subscription.
fn setup_prompt(lang : @ui.Locale) -> View {
  el(
    Section,
    attrs=[
      Id(Setup),
      Class("ui-split-row"),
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
fn setup_instructions(lang : @ui.Locale) -> View {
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
  let t = key => lang.text(key)
  let form = @ui.wired_trial
  let fields : Array[View] = @ui.address_fields().map(field => {
    text_input(Address(field), t(field.label()), ltr=true)
  })
  settings_panel([
    settings_heading(
      lang,
      form.editor,
      t(Wired),
      "sliders-horizontal",
      toggle=t(form.toggle_label),
    ),
    reading(Pool, placeholder="—"),
    @panels.dhcp.view(state="absent"),
    trial_panel(lang, form, [
      hint(t(WiredInfo)),
      checkbox(SetDhcp, t(WanDhcp)),
      form_grid(fields),
      checkbox(SetHttp, t(AllowHttp)),
      @panels.reservations(lang),
      setup_instructions(lang),
    ]),
  ])
}
