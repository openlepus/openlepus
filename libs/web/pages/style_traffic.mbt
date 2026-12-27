///|
fn traffic_rules() -> @css.Stylesheet {
  [
    Global(@css.class_name("traffic"), [Padding([Px(11), Px(0), Px(18)])]),
    Global(@css.class_name("download"), [Color(Var(@design.c_accent))]),
    Global(@css.class_name("upload"), [Color(Var(@design.c_secondary))]),
    Global(@css.id("traffic-pause"), [
      Color(Var(@design.c_sub)),
      @design.caption,
      Padding([Px(0), Px(8)]),
      Gap([Px(6)]),
    ]),
    Global(@css.id("traffic-pause").descendant(@css.class_name("icon")), [
      Width(Px(15)),
      Height(Px(15)),
    ]),
    Group(
      [
        @css.id("traffic-pause")
        .not([@css.attr_eq("data-state", "held")])
        .child(@css.universal().nth_child(1, 3)),
        @css.id("traffic-pause")
        .attr_eq("data-state", "held")
        .child(@css.universal().nth_child(-1, 2)),
      ],
      [Display(None)],
    ),
    Global(@css.id("traffic-pause").attr_eq("data-state", "held"), [
      Color(Var(@design.c_accent)),
      Background([Var(@design.c_soft)]),
    ]),
    Global(@css.class_name("rates"), [
      Display(Grid),
      GridTemplateColumns([Repeat(2, [MinMax(Zero, Fr(1))])]),
      Margin([Px(12), Px(0), Px(24)]),
    ]),
    Global(@css.class_name("rate-label"), [FontWeight(600), Gap([Px(4)])]),
    Global(@css.class_name("rate-label").after(), [
      Content(Text("")),
      Width(Px(20)),
      MarginInline([Px(6), Px(0)]),
      BorderTop([Px(2), Solid, CurrentColor]),
    ]),
    Global(
      @css.class_name("upload").descendant(
        @css.class_name("rate-label").after(),
      ),
      [BorderTopStyle(Dashed)],
    ),
    Global(@css.class_name("reading"), [
      AlignItems(Baseline),
      Gap([Px(7)]),
      FlexWrap(Wrap),
    ]),
    Global(@css.class_name("reading").descendant(@css.tag(Strong)), [
      Color(Var(@design.c_text)),
      FontWeight(630),
      FontSize(Clamp(Px(32), Vw(3.4), Px(46))),
      LineHeight(Number(1.25)),
      LetterSpacing(Em(-0.04)),
      OverflowWrap(Anywhere),
    ]),
    Global(@css.class_name("reading").descendant(@css.tag(Span)), [
      Color(Var(@design.c_sub)),
      FontSize(Px(15)),
      FontWeight(500),
    ]),
    Global(@css.id("traffic-plot"), [
      Height(Clamp(Px(138), Vh(18), Px(204))),
      Position(Relative),
      Cursor(Crosshair),
      TouchAction(PanY),
      Color(Var(@design.c_muted)),
      FontSize(Px(12)),
      Background([
        Layer(
          LinearGradient(ToRight, [
            Stop(Var(@design.c_grid), Px(1)),
            Stop(Transparent, Px(1)),
          ]),
          [Zero, Zero],
          [Percent(12.5), Percent(100)],
        ),
      ]),
    ]),
    Global(@css.id("traffic-plot").descendant(@css.tag(Svg)), [
      Position(Absolute),
      Inset(Px(0)),
      Width(Percent(100)),
      Height(Percent(100)),
      Overflow([Visible]),
    ]),
    Group([@css.id("traffic-scale"), @css.id("traffic-empty")], [
      Position(Absolute),
      Background([Var(@design.c_page)]),
      Padding([Px(1), Px(4)]),
      PointerEvents(None),
    ]),
    Global(@css.id("traffic-scale"), [Top(Px(-10)), Left(Px(0))]),
    Global(@css.id("traffic-empty"), [
      Inset(Px(0)),
      Width(FitContent),
      Height(FitContent),
      Margin([Auto]),
      @design.caption,
    ]),
    Group(
      [
        @css.id("traffic-scale").empty(),
        @css.id("traffic-empty").empty(),
        @css.id("traffic-cursor"),
      ],
      [Display(None)],
    ),
    Global(
      @css.class_name("traffic")
      .has([@css.attr_eq("data-state", "held")])
      .descendant(@css.id("traffic-cursor")),
      [
        Display(Block),
        Position(Absolute),
        InsetBlock([Px(0)]),
        BorderLeft([Px(1), Dashed, Var(@design.c_text)]),
      ],
    ),
    Global(@css.class_name("traffic-axis"), [
      MarginTop(Px(8)),
      FontSize(Px(12)),
      MinHeight(Px(18)),
      Color(Var(@design.c_muted)),
    ]),
    Global(
      @css.class_name("traffic")
      .has([@css.attr_eq("data-state", "held")])
      .descendant(@css.id("traffic-when")),
      [Color(Var(@design.c_accent)), FontWeight(600)],
    ),
    Group(
      [
        @css.class_name("steps").empty(),
        @css.id("activity-more").empty(),
        @css.id("activity-status").empty(),
        @css.id("activity-rows").empty(),
      ],
      [Display(None)],
    ),
    Global(@css.class_name("steps"), [
      WhiteSpace(PreLine),
      BorderInlineStart([Px(3), Solid, Var(@design.c_accent)]),
      Padding([Px(4), Px(10)]),
      FontSize(Px(14)),
      LineHeight(Number(1.6)),
      OverflowWrap(Anywhere),
    ]),
    Group(
      [
        @css.class_name("steps").attr_eq("data-state", "warning"),
        @css.class_name("steps").attr_eq("data-state", "error"),
      ],
      [BorderInlineStart([Px(3), Solid, Var(@design.c_warn)])],
    ),
    Global(@css.class_name("steps").attr_eq("data-state", "error"), [
      Background([Var(@design.c_negative)]),
    ]),
    Global(@css.id("device-activity"), [
      Margin([Px(12), Px(0)]),
      OverflowWrap(Anywhere),
    ]),
    Global(
      @css.id("device-activity").descendant(@css.selector(@design.split_row)),
      [FlexWrap(Wrap), Gap([Px(6)])],
    ),
    Global(@css.id("device-activity").descendant(@css.tag(H3)), [
      FontSize(Px(16)),
      Margin([Px(0)]),
    ]),
    Group(
      [
        @css.id("activity-rows")
        .descendant(@css.tag(Li).attr_eq("data-state", "warning"))
        .child(@css.universal().last_child()),
        @css.id("activity-rows")
        .descendant(@css.tag(Li).attr_eq("data-state", "error"))
        .child(@css.universal().last_child()),
      ],
      [Color(Var(@design.c_warn)), FontWeight(600)],
    ),
    Global(@css.id("activity-status"), [Color(Var(@design.c_sub))]),
    Global(@css.id("activity-rows"), [
      Height(Min([Rem(16), Vh(40)])),
      Overflow([Auto]),
      ListStyle(None),
      Margin([Px(6), Px(0)]),
      Padding([Px(0)]),
      FontSize(Px(14)),
    ]),
    Global(@css.id("activity-rows").descendant(@css.tag(Li)), [
      Display(Grid),
      GridTemplateColumns([MinMax(Zero, Fr(1)), FitContent(Percent(48))]),
      Gap([Px(4)]),
      BorderBottom([Px(1), Solid, Var(@design.c_border)]),
      Padding([Px(10), Px(0)]),
    ]),
    Global(
      @css.id("activity-rows")
      .descendant(@css.tag(Li))
      .child(@css.universal().nth_child(2, 0)),
      [
        Color(Var(@design.c_sub)),
        FontVariantNumeric(TabularNums),
        @design.caption,
      ],
    ),
  ]
}
