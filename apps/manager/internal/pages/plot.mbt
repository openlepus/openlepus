///|
fn chart_svg() -> Html {
  el(
    Svg,
    attrs=[
      ViewBox("0 0 \{@ui.PLOT_WIDTH} \{@ui.PLOT_HEIGHT}"),
      PreserveAspectRatio("none"),
      AriaHidden(true),
    ],
    [
      el(Defs, [
        el(LinearGradient, attrs=[Id(Fill), X1(0), Y1(0), X2(0), Y2(1)], [
          el(Stop, attrs=[StopColor("currentColor"), StopOpacity(".23")], []),
          el(
            Stop,
            attrs=[Offset("1"), StopColor("currentColor"), StopOpacity(".015")],
            [],
          ),
        ]),
      ]),
      el(Path, attrs=[Id(Area), Fill("url(#fill)")], []),
      el(
        Path,
        attrs=[
          Id(Line),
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
fn trend_card(lang : @ui.Locale, selector : Html) -> Html {
  let ticks = Array::makei(@ui.PLOT_TICKS, i => {
    el(Span, attrs=[Id(Tick(i))], [])
  })
  let labels = Array::makei(@ui.PLOT_TICKS, i => el(Span, attrs=[Id(At(i))], []))
  card("trend", lang.text(Trend), "chart-spline", tools=[selector], [
    div("legend", [
      el(Span, [Text(lang.text(UsedMemory))]),
      el(Span, attrs=[Id(Span)], []),
    ]),
    el(Div, attrs=[Class("chart"), Id(Chart), DataPoints(0)], [
      el(Div, attrs=[Class("ticks"), AriaHidden(true)], ticks),
      el(
        Div,
        attrs=[
          Class("plot"),
          Id(Plot),
          Tabindex(0),
          Role("slider"),
          AriaLabel(lang.text(Inspect)),
          AriaValuemin(0),
          AriaValuemax(0),
          AriaValuenow(0),
          AriaValuetext(lang.text(Waiting)),
        ],
        [
          el(
            Div,
            attrs=[Class("grid"), AriaHidden(true)],
            Array::make(@ui.PLOT_TICKS, el(I, [])),
          ),
          chart_svg(),
          el(Span, attrs=[Id(Latest)], []),
          el(Div, attrs=[Id(Cursor), AriaHidden(true)], [
            div("bubble", [
              el(Span, attrs=[Id(SampleTime)], []),
              el(Strong, attrs=[Id(SampleValue)], []),
            ]),
          ]),
          el(Div, attrs=[Class("axis"), AriaHidden(true)], labels),
        ],
      ),
      el(Span, attrs=[Id(Empty)], [Text(lang.text(WaitingMemory))]),
    ]),
  ])
}
