///|
fn operation_steps(editor : @ui.Editor) -> Html {
  el(Div, attrs=[Class("steps"), Id(Operation(editor)), Role("status")], [])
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
    div("row", [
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

///|
fn activity_rules() -> Array[Rule] {
  [
    Style(
      ".steps:empty,#activity-more:empty,#activity-status:empty,#activity-rows:empty",
      [Display(None)],
    ),
    Style(".steps", [
      WhiteSpace("pre-line"),
      BorderInlineStart("3px solid var(--accent)"),
      Padding(Spacing([4, 10])),
      FontSize(Px(14)),
      LineHeight(1.6),
      OverflowWrap("anywhere"),
    ]),
    Style(".steps[data-state=warning],.steps[data-state=error]", [
      BorderInlineStart("3px solid var(--warn)"),
    ]),
    Style(".steps[data-state=error]", [Background(Token(Negative))]),
    Style("#device-activity", [
      Margin(Spacing([12, 0])),
      OverflowWrap("anywhere"),
    ]),
    Style("#device-activity .row", [FlexWrap("wrap"), Gap(Px(6))]),
    Style("#device-activity h3", [FontSize(Px(16)), Margin(Px(0))]),
    Style(
      "#activity-rows li[data-state=warning]>:last-child,#activity-rows li[data-state=error]>:last-child",
      [Color(Token(Warn)), FontWeight(600)],
    ),
    Style("#activity-status", [Color(Token(Sub))]),
    Style("#activity-rows", [
      Height(Computed("min(16rem,40vh)")),
      Overflow("auto"),
      ListStyle("none"),
      Margin(Spacing([6, 0])),
      Padding(Px(0)),
      FontSize(Px(14)),
    ]),
    Style("#activity-rows li", [
      Display(Grid),
      GridTemplateColumns("minmax(0,1fr) fit-content(48%)"),
      Gap(Px(4)),
      BorderBottom("1px solid var(--border)"),
      Padding(Spacing([10, 0])),
    ]),
    Style("#activity-rows li>:nth-child(even)", [
      Color(Token(Sub)),
      FontVariantNumeric("tabular-nums"),
      FontSize(Px(13)),
    ]),
  ]
}
