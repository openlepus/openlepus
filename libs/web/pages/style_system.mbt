///|
fn device_rules() -> Array[Rule] {
  [
    Style(".device", [
      Isolation("isolate"),
      Position(Relative),
      Overflow("hidden"),
      Background(
        Literal(
          "radial-gradient(ellipse 65% 115% at 95% 70%, var(--glow), transparent 100%), var(--page)",
        ),
      ),
    ]),
    Style(".device::before", [
      Content("\"\""),
      Position(Absolute),
      Inset(Px(0)),
      ZIndex(-1),
      Background(
        Literal(
          "radial-gradient(circle, var(--dots) .9px, transparent 1.1px) 0 0 / 14px 14px",
        ),
      ),
      Opacity(0.64),
      MaskImage("linear-gradient(110deg, transparent 32%, black 100%)"),
    ]),
    Style(".product", [
      Position(Absolute),
      ZIndex(-1),
      Width(Percent(47)),
      Top(Percent(54)),
      Right(Percent(3.1)),
      Transform("translateY(-50%)"),
    ]),
    Style(".gateway", [
      Display(Block),
      Width(Percent(100)),
      Filter("drop-shadow(0 15px 12px #1415301c)"),
    ]),
    Style(".emblem", [
      Position(Absolute),
      Width(Percent(11)),
      Left(Percent(44.5)),
      Top(Percent(29)),
      Transform("matrix(.94,.15,-.52,.51,0,0)"),
      Opacity(0.78),
    ]),
    Style(".device dl", [MarginTop(Px(27)), Width(Percent(55))]),
    Style("dt, .gauge", [Color(Token(Sub))]),
    Style(".name", [Gap(Px(5)), Margin(Spacing([3, 0, 21]))]),
    Style("#hostname, #uptime", [
      FontSize(Computed("clamp(18px, 2vw, 24px)")),
      LineHeight(1.35),
      LetterSpacing(Computed("-.6px")),
      FontWeight(600),
      OverflowWrap("anywhere"),
    ]),
    Style("#uptime", [MarginTop(Px(4)), FontSize(Px(22))]),
    Style("#copy", [Width(Px(TOUCH)), Height(Px(TOUCH)), Color(Token(Muted))]),
    Style("#copy .icon, .tip .icon", [Width(Px(16)), Height(Px(16))]),
    Style("#notice:not(:empty)", [
      Position(Absolute),
      Top(Px(57)),
      Left(Px(26)),
      BorderRadius(Px(6)),
      Padding(Spacing([4, 9])),
      Background(Token(Text)),
      Color(Token(Surface)),
      FontSize(Px(12)),
    ]),
  ]
}

///|
fn memory_rules() -> Array[Rule] {
  [
    Style(".tip", [
      Width(Px(TOUCH)),
      Height(Px(TOUCH)),
      Margin(Px(0)),
      AnchorName("--tip"),
    ]),
    Style("[popover]", [
      Position(Fixed),
      Inset(Auto),
      PositionAnchor("--tip"),
      Top(Computed("anchor(bottom)")),
      Right(Computed("anchor(right)")),
      Margin(Spacing([6, 0])),
      Padding(Spacing([12, 16])),
      Width(Computed("min(285px, 86vw)")),
      FontSize(Px(13)),
      BorderRadius(Px(10)),
      BoxShadow(Literal("0 6px 20px #14153018")),
    ]),
    Style(".allocation", [
      Display(Flex),
      AlignItems("center"),
      Gap(Percent(10)),
      Margin(Computed("26px 3% 5px")),
    ]),
    Style(".gauge", [
      FlexShrink(0),
      Width(Computed("min(36%, 150px)")),
      AspectRatio(1),
      Display(Flex),
      Position(Relative),
      AlignItems("center"),
      JustifyContent(Center),
      FlexDirection("column"),
      FontSize(Px(13)),
      LineHeight(1.35),
    ]),
    Style(".gauge svg", [
      Position(Absolute),
      Inset(Px(0)),
      Width(Percent(100)),
      Transform("rotate(-90deg)"),
    ]),
    Style(".gauge circle", [Fill("none"), Stroke(Token(Track)), StrokeWidth(11)]),
    Style(".gauge #bar", [Stroke(Token(Accent))]),
    Style("#percent", [
      Color(Token(Text)),
      FontSize(Px(30)),
      LetterSpacing(Px(-1)),
      MarginBottom(Px(1)),
    ]),
    Style(".memory dl", [Flex(1)]),
    Style(".memory dl div", [
      Display(Flex),
      AlignItems("center"),
      JustifyContent(SpaceBetween),
      Padding(Spacing([10, 0])),
      Gap(Px(8)),
    ]),
    Style(".memory dl div:first-child", [
      BorderBottom("1px solid var(--border)"),
      MarginBottom(Px(5)),
      PaddingTop(Px(0)),
      PaddingBottom(Px(15)),
    ]),
    Style(".memory dl div:last-child", [PaddingBottom(Px(0))]),
    Style(".memory dt", [FlexShrink(0), Gap(Px(9))]),
    Style(".memory dd", [
      FontSize(Px(16)),
      FontWeight(600),
      LetterSpacing(Computed("-.25px")),
      OverflowWrap("anywhere"),
      TextAlign("right"),
    ]),
    Style(
      ".memory dl div:not(:first-child) dt::before, .legend span:first-child::before",
      [
        Content("\"\""),
        Width(Px(9)),
        Height(Px(9)),
        Background(Token(Accent)),
        BorderRadius(Px(3)),
      ],
    ),
    Style(".memory dl div:last-child dt::before", [Background(Token(Track))]),
  ]
}

///|
fn trend_rules() -> Array[Rule] {
  [
    Style(".trend", [GridColumn("1 / -1"), PaddingBottom(Px(26))]),
    Style(".segments", [
      Display(Flex),
      Padding(Px(3)),
      Background(Token(Soft)),
      BorderRadius(Px(9)),
    ]),
    Style(".segments button", [
      MinWidth(Px(71)),
      MinHeight(Px(TOUCH)),
      FontSize(Px(13)),
      Color(Token(Sub)),
      BorderRadius(Px(6)),
    ]),
    Style(".segments button[aria-pressed=\"true\"]", [
      Background(Token(Surface)),
      Color(Token(Accent)),
      BoxShadow(Literal("0 1px 4px #14153020")),
    ]),
    Style(".legend", [
      Margin(Spacing([16, 0, 24])),
      Color(Token(Sub)),
      FontSize(Px(13)),
    ]),
    Style(".legend span", [Gap(Px(8))]),
    Style("#span", [Color(Token(Muted)), FontSize(Px(12))]),
    Style(".chart", [
      Position(Relative),
      Display(Grid),
      GridTemplateColumns("auto 1fr"),
      Height(Computed("clamp(170px, 24vh, 260px)")),
      Margin(Spacing([0, 7, 30, 0])),
      Gap(Px(15)),
      Color(Token(Muted)),
      FontSize(Px(12)),
    ]),
    Style(".ticks, .grid", [
      Display(Flex),
      FlexDirection("column"),
      JustifyContent(SpaceBetween),
    ]),
    Style(".ticks", [TextAlign("right"), MinWidth(Px(64)), LineHeight(0)]),
    Style(".grid, .plot svg", [
      Position(Absolute),
      Inset(Px(0)),
      Width(Percent(100)),
      Height(Percent(100)),
      PointerEvents("none"),
    ]),
    Style(".grid i", [BorderTop("1px dashed var(--grid)")]),
    Style(".grid i:last-child", [BorderTopStyle("solid")]),
    Style(".plot", [
      Position(Relative),
      Cursor(Crosshair),
      Color(Token(Accent)),
      TouchAction("pan-y"),
      OutlineOffset(Px(5)),
    ]),
    Style(".axis", [Color(Token(Muted))]),
    Style(".axis span", [
      Position(Absolute),
      Top(Computed("calc(100% + 11px)")),
      Transform("translateX(-50%)"),
    ]),
    Style(".axis span:nth-child(1)", [Left(Px(0)), Transform("none")]),
    Style(".axis span:nth-child(2)", [Left(Percent(25))]),
    Style(".axis span:nth-child(3)", [Left(Percent(50))]),
    Style(".axis span:nth-child(4)", [Left(Percent(75))]),
    Style(".axis span:nth-child(5)", [Right(Px(0)), Transform("none")]),
    Style("#latest, #cursor::before", [
      Position(Absolute),
      Content("\"\""),
      Background(Literal("currentColor")),
      Width(Px(10)),
      Height(Px(10)),
      Border("2px solid var(--surface)"),
      BorderRadius(Percent(50)),
      Transform("translate(-50%, -50%)"),
      Left(Percent(100)),
      BoxShadow(
        Literal("0 0 0 4px color-mix(in srgb, currentColor 14%, transparent)"),
      ),
    ]),
    Style("#cursor", [
      Display(None),
      Position(Absolute),
      InsetBlock(Px(0)),
      BorderLeft("1px dashed var(--accent)"),
      PointerEvents("none"),
    ]),
    Style("#cursor[data-show=\"true\"]", [Display(Block)]),
    Style("#cursor::before", [
      Top(Computed("var(--y)")),
      BoxSizing("border-box"),
    ]),
    Style(".bubble", [
      Position(Absolute),
      Top(Px(0)),
      Left(Px(13)),
      MinWidth(Px(115)),
      Padding(Spacing([9, 12])),
      Background(Token(Text)),
      Color(Token(Surface)),
      BorderRadius(Px(8)),
    ]),
    Style(".bubble strong", [Display(Block), FontSize(Px(14))]),
    Style("#cursor[data-side=\"left\"] .bubble", [Left(Auto), Right(Px(13))]),
    Style("#empty", [
      PointerEvents("none"),
      Position(Absolute),
      Inset(Px(0)),
      Margin(Auto),
      Width(Computed("fit-content")),
      Height(Computed("fit-content")),
      Background(Token(Surface)),
      Padding(Spacing([5, 12])),
      FontSize(Px(13)),
    ]),
    Style(
      ".chart:not([data-points=\"0\"], [data-points=\"1\"]) #empty, .chart[data-points=\"0\"] #latest",
      [Display(None)],
    ),
    Style("body:has(#status:not([data-state=\"fresh\"])) :is(#bar, .plot)", [
      Filter("saturate(.15)"),
    ]),
  ]
}

///|
fn dialog_rules() -> Array[Rule] {
  [
    Style("dialog", [
      Width(Computed("min(428px, 90vw)")),
      Padding(Spacing([22, 25, 26])),
      BoxShadow(Literal("0 18px 60px #080a2133")),
    ]),
    Style("dialog::backdrop", [Background(Literal("#14153059"))]),
    Style("dialog h3", [Margin(Spacing([20, 0, 5])), FontSize(Px(14))]),
    Style("dialog p", [Color(Token(Sub)), LineHeight(1.7)]),
  ]
}
