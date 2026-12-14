///|
fn chart_svg() -> Html {
  el(
    Svg,
    attrs=[
      ViewBox("0 0 1000 200"),
      PreserveAspectRatio("none"),
      AriaHidden(true),
    ],
    [
      el(Defs, [
        el(LinearGradient, attrs=[Id("fill"), X1(0), Y1(0), X2(0), Y2(1)], [
          el(Stop, attrs=[StopColor("currentColor"), StopOpacity(".23")], []),
          el(
            Stop,
            attrs=[Offset("1"), StopColor("currentColor"), StopOpacity(".015")],
            [],
          ),
        ]),
      ]),
      el(Path, attrs=[Id("area"), Fill("url(#fill)")], []),
      el(
        Path,
        attrs=[
          Id("line"),
          Fill("none"),
          Stroke("currentColor"),
          StrokeWidth("2.4"),
          StrokeLinejoin("round"),
          StrokeLinecap("round"),
          VectorEffect("non-scaling-stroke"),
        ],
        [],
      ),
    ],
  )
}

///|
fn trend_card(lang : @model.Locale, selector : Html) -> Html {
  let ticks = Array::makei(5, i => el(Span, attrs=[Id("tick\{i}")], []))
  let labels = Array::makei(5, i => el(Span, attrs=[Id("at\{i}")], []))
  card("trend", lang.text("trend"), "chart-spline", tools=[selector], [
    div("legend", [
      el(Span, [Text(lang.text("used_memory"))]),
      el(Span, attrs=[Id("span")], []),
    ]),
    el(Div, attrs=[Class("chart"), Id("chart"), DataPoints(0)], [
      el(Div, attrs=[Class("ticks"), AriaHidden(true)], ticks),
      el(
        Div,
        attrs=[
          Class("plot"),
          Id("plot"),
          Tabindex(0),
          Role("slider"),
          AriaLabel(lang.text("inspect")),
          AriaValuemin(0),
          AriaValuemax(0),
          AriaValuenow(0),
          AriaValuetext(lang.text("waiting")),
        ],
        [
          el(
            Div,
            attrs=[Class("grid"), AriaHidden(true)],
            Array::make(5, el(I, [])),
          ),
          chart_svg(),
          el(Span, attrs=[Id("latest")], []),
          el(Div, attrs=[Id("cursor"), AriaHidden(true)], [
            div("bubble", [
              el(Span, attrs=[Id("sample-time")], []),
              el(Strong, attrs=[Id("sample-value")], []),
            ]),
          ]),
          el(Div, attrs=[Class("axis"), AriaHidden(true)], labels),
        ],
      ),
      el(Span, attrs=[Id("empty")], [Text(lang.text("waiting_memory"))]),
    ]),
  ])
}
