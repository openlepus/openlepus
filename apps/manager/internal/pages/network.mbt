///|
fn interface_card(lang : @ui.Locale, port : @ui.Port) -> Html {
  let (title, initial) : (@ui.Message, @ui.Message) = match port {
    Wan => (Wan, Checking)
    Lan => (Lan, Local)
  }
  div("card ports interface", [
    div("row", [
      el(H2, [Text(lang.text(title))]),
      el(Span, attrs=[Id(Link(port))], [Text(lang.text(initial))]),
    ]),
    el(Strong, attrs=[Id(Ip(port))], [Text("—")]),
    el(Span, attrs=[Id(Flow(port))], [Text("—")]),
  ])
}

///|
fn clients_card(lang : @ui.Locale) -> Html {
  div("card ports leases", [
    network_heading(lang.text(Leases), "M4 4h16v12H4z M12 16v4 M8 20h8"),
    el(Span, attrs=[Id(Leases)], [Text(lang.text(Reading))]),
    el(Span, attrs=[Id(ServiceHealth), Role("status")], []),
  ])
}

///|
fn trial_panel(
  lang : @ui.Locale,
  form : @ui.TrialEditor,
  fields : Array[Html],
) -> Html {
  el(
    Div,
    attrs=[Id(Panel(form.editor)), Class("editor")],
    [
      ..fields,
      div("actions", [
        el(Button, attrs=[Id(form.apply), Type("button"), Disabled], [
          Text(lang.text(form.apply_label)),
        ]),
        el(Button, attrs=[Id(form.confirm), Type("button"), Disabled], [
          Text(lang.text(Confirm)),
        ]),
        el(Span, attrs=[Role("status"), Id(form.result)], []),
      ]),
    ],
  )
}

///|
fn editor_toggle(
  lang : @ui.Locale,
  editor : @ui.Editor,
  label : String,
) -> Html {
  el(
    Button,
    attrs=[
      Type("button"),
      Class("editor-toggle"),
      Id(Toggle(editor)),
      AriaLabel(label),
      AriaExpanded(false),
      AriaControls(Panel(editor)),
    ],
    [Text(lang.text(Settings))],
  )
}

///|
fn network_heading(title : String, path : String) -> Html {
  el(H2, [
    el(Svg, attrs=[Class("icon"), AriaHidden(true), ViewBox("0 0 24 24")], [
      el(Path, attrs=[PathData(path)], []),
    ]),
    Text(title),
  ])
}
