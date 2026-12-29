///|
/// Static labels, scales, series and interaction targets are emitted once.
/// The browser updates only the sample-dependent text and path coordinates.
fn traffic_section(lang : @ui.Locale, show_volume~ : Bool = false) -> View {
  let pause = el(Button, attrs=[Id(TrafficPause), Type("button"), Disabled], [
    icon("pause"),
    el(Span, [Text(lang.text(PauseTraffic))]),
    icon("play"),
    el(Span, [Text(lang.text(ResumeTraffic))]),
  ])
  let directions = [@ui.Direction::Download, Upload]
  card("traffic", lang.text(RateTitle), "activity", tools=[pause], [
    div(
      "rates",
      directions.map(direction => {
        div(
          direction.name(),
          [
            el(Span, attrs=[Class("rate-label")], [
              icon(
                if direction == Download {
                  "arrow-down-left"
                } else {
                  "arrow-up-right"
                },
              ),
              Text(lang.text(RateLabel(direction))),
            ]),
            el(Div, attrs=[Class("reading"), Dir("ltr")], [
              el(Strong, attrs=[Id(Rate(direction))], [Text("—")]),
              el(Span, attrs=[Id(RateUnit(direction))], []),
            ]),
            ..if show_volume {
              [
                el(
                  Span,
                  attrs=[
                    Class("transfer-volume"),
                    Id(PlugField(direction.name() + "-volume")),
                  ],
                  [],
                ),
              ]
            } else {
              []
            },
          ],
        )
      }),
    ),
    el(
      Div,
      attrs=[
        Id(TrafficPlot),
        Tabindex(0),
        Role("slider"),
        Dir("ltr"),
        DataPoints(0),
        AriaLabel(lang.text(InspectRate)),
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
        el(
          Svg,
          attrs=[
            ViewBox("0 0 \{@ui.PLOT_WIDTH} \{@ui.PLOT_HEIGHT}"),
            PreserveAspectRatio("none"),
            AriaHidden(true),
          ],
          [
            el(
              Defs,
              directions.map(direction => {
                el(
                  LinearGradient,
                  attrs=[
                    Id(Wash(direction)),
                    Class(direction.name()),
                    X1(0),
                    Y1(0),
                    X2(0),
                    Y2(1),
                  ],
                  [
                    el(
                      Stop,
                      attrs=[StopColor("currentColor"), StopOpacity(".22")],
                      [],
                    ),
                    el(
                      Stop,
                      attrs=[
                        Offset("1"),
                        StopColor("currentColor"),
                        StopOpacity(".015"),
                      ],
                      [],
                    ),
                  ],
                )
              }),
            ),
            ..directions.map(direction => {
              el(
                Path,
                attrs=[
                  Id(Shade(direction)),
                  Fill("url(#" + @ui.Element::Wash(direction).id() + ")"),
                ],
                [],
              )
            }),
            ..directions.map(direction => {
              el(
                Path,
                attrs=[
                  Id(Trace(direction)),
                  Class(direction.name()),
                  Fill("none"),
                  Stroke("currentColor"),
                  StrokeWidth("2.1"),
                  StrokeLinejoin("round"),
                  StrokeLinecap("round"),
                  VectorEffect("non-scaling-stroke"),
                  ..if direction == Upload {
                    [Attribute::StrokeDasharray("5 4")]
                  } else {
                    []
                  },
                ],
                [],
              )
            }),
          ],
        ),
        el(Span, attrs=[Id(TrafficScale)], []),
        el(Span, attrs=[Id(TrafficEmpty)], [Text(lang.text(NoRate))]),
        el(Span, attrs=[Id(TrafficCursor), AriaHidden(true)], []),
      ],
    ),
    el(
      Div,
      attrs=[
        Class("ui-split-row"),
        Inline(@design.split_row),
        Class("traffic-axis"),
        Dir("ltr"),
      ],
      [
        el(Span, attrs=[Id(TrafficSpan)], []),
        el(Span, attrs=[Id(TrafficWhen)], []),
      ],
    ),
  ])
}
