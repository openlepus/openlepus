///|
fn system_rules() -> @css.Stylesheet {
  [
    Global(@css.class_name("device"), [
      Isolation(Isolate),
      Position(Relative),
      Overflow([Hidden]),
      Background([
        RadialGradient(
          Ellipse(Percent(65), Percent(115)),
          [Percent(95), Percent(70)],
          [Color(Var(@design.c_glow)), Stop(Transparent, Percent(100))],
        ),
        Var(@design.c_page),
      ]),
    ]),
    Global(@css.class_name("device").before(), [
      Content(Text("")),
      Position(Absolute),
      Inset(Px(0)),
      ZIndex(Integer(-1)),
      Background([
        Layer(
          RadialGradient(Circle, [], [
            Stop(Var(@design.c_dots), Px(9) / Number(10)),
            Stop(Transparent, Px(11) / Number(10)),
          ]),
          [Zero, Zero],
          [Px(14), Px(14)],
        ),
      ]),
      Opacity(Number(0.64)),
      MaskImage([
        LinearGradient(Angle(Deg(110)), [
          Stop(Transparent, Percent(32)),
          Stop(Hex(0), Percent(100)),
        ]),
      ]),
    ]),
    Global(@css.class_name("product"), [
      Position(Absolute),
      ZIndex(Integer(-1)),
      Width(Percent(47)),
      Top(Percent(54)),
      Right(Percent(3.1)),
      Transform([TranslateY(Percent(-50))]),
    ]),
    Global(@css.class_name("gateway"), [
      Display(Block),
      Width(Percent(100)),
      Filter([DropShadow(Zero, Px(15), Px(12), Hex8(0x1415301c))]),
    ]),
    Global(@css.class_name("emblem"), [
      Position(Absolute),
      Width(Percent(11)),
      Left(Percent(44.5)),
      Top(Percent(29)),
      Transform([Matrix(0.94, 0.15, -0.52, 0.51, 0, 0)]),
      Opacity(Number(0.78)),
    ]),
    Global(@css.class_name("device").descendant(@css.tag(Dl)), [
      MarginTop(Px(27)),
      Width(Percent(55)),
    ]),
    Group([@css.tag(Dt), @css.class_name("gauge")], [Color(Var(@design.c_sub))]),
    Global(@css.class_name("name"), [
      Gap([Px(5)]),
      Margin([Px(3), Px(0), Px(21)]),
    ]),
    Group([@css.id("hostname"), @css.id("uptime")], [
      FontSize(Clamp(Px(18), Vw(2), Px(24))),
      LineHeight(Number(1.35)),
      LetterSpacing(Calc(Px(-60) / Number(100))),
      FontWeight(600),
      OverflowWrap(Anywhere),
    ]),
    Global(@css.id("uptime"), [MarginTop(Px(4)), FontSize(Px(22))]),
    Global(@css.id("copy"), [
      Width(Px(44)),
      Height(Px(44)),
      Color(Var(@design.c_muted)),
    ]),
    Group(
      [
        @css.id("copy").descendant(@css.selector(@design.icon)),
        @css.attr("popovertarget").descendant(@css.selector(@design.icon)),
      ],
      [Width(Px(16)), Height(Px(16))],
    ),
    Global(@css.id("notice").not([@css.universal().empty()]), [
      Position(Absolute),
      Top(Px(57)),
      Left(Px(26)),
      @design.control_radius,
      Padding([Px(4), Px(9)]),
      Background([Var(@design.c_text)]),
      Color(Var(@design.c_surface)),
      FontSize(Px(12)),
    ]),
    Global(@css.attr("popovertarget"), [
      Width(Px(44)),
      Height(Px(44)),
      Margin([Px(0)]),
      AnchorName(Named(tip)),
    ]),
    Global(@css.attr("popover"), [
      Position(Fixed),
      Inset(Auto),
      PositionAnchor(Named(tip)),
      Top(Anchor(Bottom)),
      Right(Anchor(Right)),
      Margin([Px(6), Px(0)]),
      Padding([Px(12), Px(16)]),
      Width(Min([Px(285), Vw(86)])),
      @design.caption,
      BorderRadius([Px(10)]),
      BoxShadow([Shadow(Zero, Px(6), Px(20), Zero, Hex8(0x14153018))]),
    ]),
    Global(@css.class_name("allocation"), [
      Display(Flex),
      AlignItems(Center),
      Gap([Percent(10)]),
      Margin([Px(26), Percent(3), Px(5)]),
    ]),
    Global(@css.class_name("gauge"), [
      FlexShrink(Number(0)),
      Width(Min([Percent(36), Px(150)])),
      AspectRatio(Number(1)),
      Display(Flex),
      Position(Relative),
      AlignItems(Center),
      JustifyContent(Center),
      FlexDirection(Column),
      @design.caption,
      LineHeight(Number(1.35)),
    ]),
    Global(@css.class_name("gauge").descendant(@css.tag(Svg)), [
      Position(Absolute),
      Inset(Px(0)),
      Width(Percent(100)),
      Transform([Rotate(Deg(-90))]),
    ]),
    Global(@css.class_name("gauge").descendant(@css.tag(SvgCircle)), [
      Fill(None),
      Stroke(Paint(Var(@design.c_track))),
      StrokeWidth([Number(11)]),
    ]),
    Global(@css.class_name("gauge").descendant(@css.id("bar")), [
      Stroke(Paint(Var(@design.c_accent))),
    ]),
    Global(@css.id("percent"), [
      Color(Var(@design.c_text)),
      FontSize(Px(30)),
      LetterSpacing(Px(-1)),
      MarginBottom(Px(1)),
    ]),
    Global(@css.class_name("memory").descendant(@css.tag(Dl)), [Flex(Number(1))]),
    Global(
      @css.class_name("memory")
      .descendant(@css.tag(Dl))
      .descendant(@css.tag(Div)),
      [
        Display(Flex),
        AlignItems(Center),
        JustifyContent(SpaceBetween),
        Padding([Px(10), Px(0)]),
        @design.field_gap,
      ],
    ),
    Global(
      @css.class_name("memory")
      .descendant(@css.tag(Dl))
      .descendant(@css.tag(Div).first_child()),
      [
        BorderBottom([Px(1), Solid, Var(@design.c_border)]),
        MarginBottom(Px(5)),
        PaddingTop(Px(0)),
        PaddingBottom(Px(15)),
      ],
    ),
    Global(
      @css.class_name("memory")
      .descendant(@css.tag(Dl))
      .descendant(@css.tag(Div).last_child()),
      [PaddingBottom(Px(0))],
    ),
    Global(@css.class_name("memory").descendant(@css.tag(Dt)), [
      FlexShrink(Number(0)),
      Gap([Px(9)]),
    ]),
    Global(@css.class_name("memory").descendant(@css.tag(Dd)), [
      FontSize(Px(16)),
      FontWeight(600),
      LetterSpacing(Calc(Px(-25) / Number(100))),
      OverflowWrap(Anywhere),
      TextAlign(Right),
    ]),
    Group(
      [
        @css.class_name("memory")
        .descendant(@css.tag(Dl))
        .descendant(@css.tag(Div).not([@css.universal().first_child()]))
        .descendant(@css.tag(Dt).before()),
        @css.class_name("legend").descendant(
          @css.tag(Span).first_child().before(),
        ),
      ],
      [
        Content(Text("")),
        Width(Px(9)),
        Height(Px(9)),
        Background([Var(@design.c_accent)]),
        BorderRadius([Px(3)]),
      ],
    ),
    Global(
      @css.class_name("memory")
      .descendant(@css.tag(Dl))
      .descendant(@css.tag(Div).last_child())
      .descendant(@css.tag(Dt).before()),
      [Background([Var(@design.c_track)])],
    ),
    Global(@css.class_name("trend"), [GridColumn(Full), PaddingBottom(Px(26))]),
    Global(@css.class_name("segments"), [
      Display(Flex),
      Padding([Px(3)]),
      Background([Var(@design.c_soft)]),
      BorderRadius([Px(9)]),
    ]),
    Global(@css.class_name("segments").descendant(@css.tag(Button)), [
      MinWidth(Px(71)),
      @design.control_height,
      @design.caption,
      Color(Var(@design.c_sub)),
      @design.control_radius,
    ]),
    Global(
      @css.class_name("segments").descendant(
        @css.tag(Button).attr_eq("aria-pressed", "true"),
      ),
      [
        Background([Var(@design.c_surface)]),
        Color(Var(@design.c_accent)),
        BoxShadow([Shadow(Zero, Px(1), Px(4), Zero, Hex8(0x14153020))]),
      ],
    ),
    Global(@css.class_name("legend"), [
      Margin([Px(16), Px(0), Px(24)]),
      Color(Var(@design.c_sub)),
      @design.caption,
    ]),
    Global(@css.class_name("legend").descendant(@css.tag(Span)), [
      @design.field_gap,
    ]),
    Global(@css.id("span"), [Color(Var(@design.c_muted)), FontSize(Px(12))]),
    Global(@css.class_name("chart"), [
      Position(Relative),
      Display(Grid),
      GridTemplateColumns([Auto, Fr(1)]),
      Height(Clamp(Px(170), Vh(24), Px(260))),
      Margin([Px(0), Px(7), Px(30), Px(0)]),
      Gap([Px(15)]),
      Color(Var(@design.c_muted)),
      FontSize(Px(12)),
    ]),
    Group([@css.class_name("ticks"), @css.class_name("grid")], [
      Display(Flex),
      FlexDirection(Column),
      JustifyContent(SpaceBetween),
    ]),
    Global(@css.class_name("ticks"), [
      TextAlign(Right),
      MinWidth(Px(64)),
      LineHeight(Number(0)),
    ]),
    Group(
      [
        @css.class_name("grid"),
        @css.class_name("plot").descendant(@css.tag(Svg)),
      ],
      [
        Position(Absolute),
        Inset(Px(0)),
        Width(Percent(100)),
        Height(Percent(100)),
        PointerEvents(None),
      ],
    ),
    Global(@css.class_name("grid").descendant(@css.tag(I)), [
      BorderTop([Px(1), Dashed, Var(@design.c_grid)]),
    ]),
    Global(@css.class_name("grid").descendant(@css.tag(I).last_child()), [
      BorderTopStyle(Solid),
    ]),
    Global(@css.class_name("plot"), [
      Position(Relative),
      Cursor(Crosshair),
      Color(Var(@design.c_accent)),
      TouchAction(PanY),
      OutlineOffset(Px(5)),
    ]),
    Global(@css.class_name("axis"), [Color(Var(@design.c_muted))]),
    Global(@css.class_name("axis").descendant(@css.tag(Span)), [
      Position(Absolute),
      Top(Calc(Percent(100) + Px(11))),
      Transform([TranslateX(Percent(-50))]),
    ]),
    Global(@css.class_name("axis").descendant(@css.tag(Span).nth_child(0, 1)), [
      Left(Px(0)),
      Transform([None]),
    ]),
    Global(@css.class_name("axis").descendant(@css.tag(Span).nth_child(0, 2)), [
      Left(Percent(25)),
    ]),
    Global(@css.class_name("axis").descendant(@css.tag(Span).nth_child(0, 3)), [
      Left(Percent(50)),
    ]),
    Global(@css.class_name("axis").descendant(@css.tag(Span).nth_child(0, 4)), [
      Left(Percent(75)),
    ]),
    Global(@css.class_name("axis").descendant(@css.tag(Span).nth_child(0, 5)), [
      Right(Px(0)),
      Transform([None]),
    ]),
    Group([@css.id("latest"), @css.id("cursor").before()], [
      Position(Absolute),
      Content(Text("")),
      Background([CurrentColor]),
      Width(Px(10)),
      Height(Px(10)),
      Border([Px(2), Solid, Var(@design.c_surface)]),
      BorderRadius([Percent(50)]),
      Transform([Translate(Percent(-50), Percent(-50))]),
      Left(Percent(100)),
      BoxShadow([
        Shadow(
          Zero,
          Zero,
          Zero,
          Px(4),
          ColorMix(Srgb, CurrentColor, 14, Transparent),
        ),
      ]),
    ]),
    Global(@css.id("cursor"), [
      Display(None),
      Position(Absolute),
      InsetBlock([Px(0)]),
      BorderLeft([Px(1), Dashed, Var(@design.c_accent)]),
      PointerEvents(None),
    ]),
    Global(@css.id("cursor").attr_eq("data-show", "true"), [Display(Block)]),
    Global(@css.id("cursor").before(), [BoxSizing(BorderBox)]),
    Global(@css.class_name("bubble"), [
      Position(Absolute),
      Top(Px(0)),
      Left(Px(13)),
      MinWidth(Px(115)),
      Padding([Px(9), Px(12)]),
      Background([Var(@design.c_text)]),
      Color(Var(@design.c_surface)),
      BorderRadius([Px(8)]),
    ]),
    Global(@css.class_name("bubble").descendant(@css.tag(Strong)), [
      Display(Block),
      FontSize(Px(14)),
    ]),
    Global(
      @css.id("cursor")
      .attr_eq("data-side", "left")
      .descendant(@css.class_name("bubble")),
      [Left(Auto), Right(Px(13))],
    ),
    Global(@css.id("empty"), [
      PointerEvents(None),
      Position(Absolute),
      Inset(Px(0)),
      Margin([Auto]),
      Width(FitContent),
      Height(FitContent),
      Background([Var(@design.c_surface)]),
      Padding([Px(5), Px(12)]),
      @design.caption,
    ]),
    Group(
      [
        @css.class_name("chart")
        .not([
          @css.attr_eq("data-points", "0"),
          @css.attr_eq("data-points", "1"),
        ])
        .descendant(@css.id("empty")),
        @css.class_name("chart")
        .attr_eq("data-points", "0")
        .descendant(@css.id("latest")),
      ],
      [Display(None)],
    ),
    Global(
      @css.tag(Body)
      .has([@css.id("status").not([@css.attr_eq("data-state", "fresh")])])
      .descendant(@css.is_any([@css.id("bar"), @css.class_name("plot")])),
      [Filter([Saturate(0.15)])],
    ),
    Global(@css.tag(Dialog), [
      Width(Min([Px(428), Vw(90)])),
      Padding([Px(22), Px(25), Px(26)]),
      BoxShadow([Shadow(Zero, Px(18), Px(60), Zero, Hex8(0x080a2133))]),
    ]),
    Global(@css.tag(Dialog).backdrop(), [Background([Hex8(0x14153059)])]),
    Global(@css.tag(Dialog).descendant(@css.tag(H3)), [
      Margin([Px(20), Px(0), Px(5)]),
      FontSize(Px(14)),
    ]),
    Global(@css.tag(Dialog).descendant(@css.tag(P)), [
      Color(Var(@design.c_sub)),
      LineHeight(Number(1.7)),
    ]),
  ]
}
