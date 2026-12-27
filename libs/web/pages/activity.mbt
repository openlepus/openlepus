///|
fn operation_steps(editor : @ui.Editor) -> View {
  @view.from_node(
    el(Div, attrs=[Class("steps"), Id(Operation(editor)), Role("status")], []),
  )
}

///|
fn activity_history(lang : @ui.Locale) -> Html {
  fn tab(id : @ui.Element, label : @ui.Message) -> Html {
    el(
      Button,
      attrs=[
        Id(id),
        Type("button"),
        AriaControls(ActivityRows),
        AriaPressed(id == ActivityAll),
      ],
      [Text(lang.text(label))],
    )
  }
  el(Section, attrs=[Id(Activity)], [
    el(Div, attrs=[Inline(@design.split_row)], [
      el(H3, [Text(lang.text(ActivityTitle))]),
      el(
        Div,
        attrs=[
          Class("segments"),
          Role("group"),
          AriaLabel(lang.text(ActivityFilter)),
        ],
        [
          tab(ActivityAll, ActivityAll),
          tab(ActivityNetwork, ActivityNetwork),
          tab(ActivitySystem, ActivitySystem),
        ],
      ),
    ]),
    el(Span, [Text(lang.text(ActivityTime))]),
    el(P, attrs=[Id(ActivityStatus), Role("status")], [Text(lang.text(Reading))]),
    el(
      Button,
      attrs=[Id(ActivityMore), Type("button"), AriaControls(ActivityRows)],
      [],
    ),
    el(
      Ul,
      attrs=[Id(ActivityRows), AriaLabel(lang.text(ActivityTitle)), Tabindex(0)],
      [],
    ),
    el(Template, attrs=[Id(ActivityRow)], [
      el(Li, [
        el(Strong, []),
        el(Span, attrs=[Dir("ltr")], []),
        el(Span, []),
        el(Span, []),
      ]),
    ]),
  ])
}
