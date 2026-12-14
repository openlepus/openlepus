///|
fn theme_rules() -> Array[Rule] {
  let palette : Array[(ThemeToken, String, String)] = [
    (Page, "#f6f7fc", "#101122"),
    (Surface, "#fff", "#1b1c34"),
    (Text, "#141530", "#f6f6ff"),
    (Sub, "#515575", "#bfc1de"),
    (Muted, "#626582", "#a4a7ca"),
    (Border, "#dfe1ee", "#343654"),
    (Grid, "#e6e7f2", "#3d4066"),
    (Soft, "#eff0fa", "#282a48"),
    (Accent, "#3432e8", "#b6b6ff"),
    (Track, "#dadbfa", "#41436b"),
    (Dots, "#acaee8", "#62649d"),
    (Glow, "#ebebff", "#2b2d5f"),
    (Warn, "#9d4c10", "#ffcd87"),
    (Negative, "#fff2d9", "#462e13"),
    (Shadow, "0 2px 4px #14153004, 0 1px 2px #14153003", "0 2px 4px #0002"),
  ]
  let light : Array[Declaration] = [ColorScheme("light")]
  let dark : Array[Declaration] = [ColorScheme("dark")]
  for (token, day, night) in palette {
    light.push(Variable(token, day))
    dark.push(Variable(token, night))
  }
  [Style(":root", light), Style(":root[data-theme=\"dark\"]", dark)]
}

///|
fn base_rules() -> Array[Rule] {
  [
    Style("*", [BoxSizing("border-box")]),
    Style("body", [
      Margin(Px(0)),
      Background(Token(Page)),
      Color(Token(Text)),
      Font(
        "14px/1.5 -apple-system, BlinkMacSystemFont, \"Segoe UI\", \"PingFang SC\", \"Microsoft YaHei\", system-ui, sans-serif",
      ),
      FontVariantNumeric("tabular-nums"),
      WebkitFontSmoothing("antialiased"),
    ]),
    Style("h1, h2, dl, dd, p", [Margin(Px(0))]),
    Style(".wrap", [Width(Computed("min(1144px, 90%)")), Margin(Auto)]),
    Style("header", [
      Background(Token(Surface)),
      BorderBottom("1px solid var(--border)"),
    ]),
    Style("header .wrap", [Height(Px(68))]),
    Style(
      ".row, .brand, .actions, .local, .name, .title, h2, button, .legend, .legend span, .memory dt",
      [Display(Flex), AlignItems("center")],
    ),
    Style(".row, .legend", [JustifyContent(SpaceBetween)]),
    Style(".brand", [
      Gap(Px(10)),
      FontSize(Px(21)),
      FontWeight(700),
      LetterSpacing(Computed("-.75px")),
    ]),
    Style(":root[data-theme=\"dark\"] .brand img", [
      Filter("brightness(0) invert(1)"),
    ]),
    Style(".icon", [
      Width(Px(19)),
      Height(Px(19)),
      Stroke(Literal("currentColor")),
      Fill("none"),
      StrokeWidth(1.85),
      StrokeLinecap("round"),
      StrokeLinejoin("round"),
      FlexShrink(0),
    ]),
  ]
}

///|
fn toolbar_rules() -> Array[Rule] {
  [
    Style(".actions", [Gap(Px(7))]),
    Style(".local", [Gap(Px(6)), FontSize(Px(13)), Color(Token(Sub))]),
    Style(".local .icon", [Width(Px(16))]),
    Style(".divider", [
      Height(Px(18)),
      Width(Px(1)),
      Background(Token(Border)),
      Margin(Spacing([0, 8, 0, 14])),
    ]),
    Style("button", [
      Font("inherit"),
      FontWeight(500),
      Color(Literal("inherit")),
      JustifyContent(Center),
      Padding(Px(0)),
      Border("0"),
      Background(Literal("transparent")),
      BorderRadius(Px(8)),
      Cursor(Pointer),
      FlexShrink(0),
      Transition("background-color .15s, color .15s"),
    ]),
    Style("button:focus-visible, .plot:focus-visible", [
      Outline("3px solid var(--accent)"),
      OutlineOffset(Px(3)),
    ]),
    Style("button:disabled", [Cursor(Default), Opacity(0.5)]),
    Style("button:enabled:hover", [
      Background(Token(Soft)),
      Color(Token(Accent)),
    ]),
    Style("button:active", [Transform("translateY(1px)")]),
    Style(".icon-btn", [Width(Px(35)), Height(Px(35)), Color(Token(Sub))]),
    Style("#language", [FontSize(Px(13)), FontWeight(600)]),
    Style(".heading", [Margin(Spacing([32, 0, 21])), Gap(Px(14))]),
    Style(".title", [FlexWrap("wrap"), Gap(Spacing([7, 14]))]),
    Style("h1", [
      FontSize(Px(26)),
      FontWeight(650),
      LetterSpacing(Computed("-.45px")),
    ]),
    Style("#feedback:not(:empty)", [
      FontSize(Px(12)),
      FontWeight(500),
      Padding(Spacing([4, 10])),
      BorderRadius(Px(20)),
      Gap(Px(7)),
      Color(Token(Sub)),
      Background(Token(Soft)),
    ]),
    Style(
      "#status:is([data-state=\"stale\"], [data-state=\"unavailable\"]) #feedback",
      [Color(Token(Warn)), Background(Token(Negative))],
    ),
    Style("#updated", [FontSize(Px(13)), Color(Token(Muted)), FlexShrink(0)]),
    MotionAllowed([Style("#bar", [Transition("stroke-dasharray .35s")])]),
  ]
}

///|
fn overview_rules() -> Array[Rule] {
  [
    Style(".fields", [
      Display(Grid),
      GridTemplateColumns("repeat(auto-fit,minmax(155px,1fr))"),
      Gap(Px(12)),
    ]),
    Style(".fields label", [
      Display(Grid),
      Gap(Px(6)),
      FontSize(Px(13)),
      Color(Token(Sub)),
    ]),
    Style(".fields input[type=text], .fields input[type=password]", [
      MinWidth(Px(0)),
      Background(Token(Soft)),
      Color(Token(Text)),
      Padding(Px(10)),
      Border("1px solid var(--border)"),
      BorderRadius(Px(8)),
    ]),
    Style("#reset-form:not([data-state=open])", [Display(None)]),
    ..transfer_rules(),
    Style("#bundle, #reset-text", [Width(Percent(100)), MinWidth(Px(0))]),
    Style(".settings button", [
      Background(Token(Accent)),
      Color(Token(Surface)),
      Padding(Spacing([9, 15])),
      BorderRadius(Px(8)),
    ]),
    Style(".settings .actions", [FlexWrap("wrap"), Gap(Px(10))]),
    Style("#\{@ui.Element::Maintenance.id()}:empty", [Display(None)]),
    Style(
      ".settings:has(#\{@ui.Element::Maintenance.id()}:not(:empty)) #\{@ui.Element::UpdateHint.id()}",
      [Display(None)],
    ),
    Style(".editor", [Display(Grid), Gap(Px(12)), MinWidth(Px(0))]),
    Style(".editor-toggle", [Display(None)]),
    Style(".ports", [Display(Grid), Gap(Px(12))]),
    Style(".ports strong", [FontSize(Px(21)), OverflowWrap("anywhere")]),
    Style(".ports span", [
      Color(Token(Sub)),
      FontSize(Px(14)),
      OverflowWrap("anywhere"),
    ]),
    Style("#release", [MinWidth(Px(0))]),
    Style("#wan-link", [Color(Token(Accent))]),
    Style("#wan-link[data-state=down]", [Color(Token(Warn))]),
    Style(".leases", [GridColumn("1 / -1")]),
    Style("#leases,#service-health", [
      WhiteSpace("pre-line"),
      OverflowWrap("anywhere"),
    ]),
    Style("#service-health:empty", [Display(None)]),
    Style(".dashboard", [
      Display(Grid),
      GridTemplateColumns("1fr 1fr"),
      Gap(Px(20)),
      PaddingBottom(Px(40)),
    ]),
    Style(".card, dialog, [popover]", [
      Border("1px solid var(--border)"),
      BorderRadius(Px(16)),
      Background(Token(Surface)),
      Color(Token(Text)),
      BoxShadow(Token(Shadow)),
    ]),
    Style(".card", [Padding(Spacing([23, 26])), MinWidth(Px(0))]),
    Style("h2", [
      FontSize(Px(17)),
      LetterSpacing(Computed("-.1px")),
      FontWeight(600),
      Gap(Px(10)),
    ]),
    Style("h2 .icon", [Width(Px(20)), Height(Px(20)), Color(Token(Accent))]),
  ]
}

///|
fn device_rules() -> Array[Rule] {
  [
    Style(".device", [
      Isolation("isolate"),
      Position(Relative),
      Overflow("hidden"),
      Background(
        Literal(
          "radial-gradient(ellipse 65% 115% at 95% 70%, var(--glow), transparent 100%), var(--surface)",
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
    Style("#copy", [Width(Px(28)), Height(Px(28)), Color(Token(Muted))]),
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
      Width(Px(32)),
      Height(Px(32)),
      Margin(Spacing([-4, -7, -4, 0])),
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
    Style(".period", [
      Display(Flex),
      Padding(Px(3)),
      Background(Token(Soft)),
      BorderRadius(Px(9)),
    ]),
    Style(".period button", [
      MinWidth(Px(71)),
      MinHeight(Px(29)),
      FontSize(Px(13)),
      Color(Token(Sub)),
      BorderRadius(Px(6)),
    ]),
    Style(".period button[aria-pressed=\"true\"]", [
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

///|
fn responsive_rules() -> Array[Rule] {
  [
    MaxWidth(1040, [
      Style(".wrap", [Width(Computed("calc(100% - 56px)"))]),
      Style(".dashboard", [Gap(Px(15))]),
      Style(".card", [Padding(Px(21))]),
      Style(".allocation", [Gap(Percent(7)), Margin(Spacing([27, 0, 0]))]),
      Style(".memory dd", [FontSize(Px(15))]),
      Style("#percent", [FontSize(Px(25))]),
      Style("#uptime", [FontSize(Px(19))]),
    ]),
    MaxWidth(800, [
      Style(".wrap", [Width(Computed("min(610px, calc(100% - 36px))"))]),
      Style("header .wrap", [Height(Px(60))]),
      Style(".brand", [FontSize(Px(18)), Gap(Px(7))]),
      Style(".brand img", [Width(Px(32)), Height(Px(32))]),
      Style(".actions", [Gap(Px(2))]),
      Style(".divider", [Margin(Spacing([0, 5, 0, 10]))]),
      Style(".local", [FontSize(Px(12))]),
      Style(".heading", [Margin(Spacing([22, 0, 17]))]),
      Style("h1", [FontSize(Px(22))]),
      Style(".dashboard", [GridTemplateColumns("minmax(0, 1fr)")]),
      Style(".card", [Padding(Spacing([19, 21])), BorderRadius(Px(14))]),
      Style("h2", [FontSize(Px(16)), Gap(Px(8))]),
      Style("h2 .icon", [Width(Px(18)), Height(Px(18))]),
      Style(".product", [Width(Computed("min(43%, 246px)")), Right(Percent(4))]),
      Style(".device dl", [MarginTop(Px(19))]),
      Style(".name", [Margin(Spacing([1, 0, 12]))]),
      Style("#hostname, #uptime", [FontSize(Px(19))]),
      Style("dt", [FontSize(Px(13))]),
      Style(".allocation", [Margin(Computed("17px 3% 0")), Gap(Percent(10))]),
      Style(".gauge", [Width(Computed("min(38%, 135px)"))]),
      Style(".trend", [PaddingBottom(Px(21))]),
      Style(".chart", [
        FontSize(Px(11)),
        MarginRight(Px(2)),
        Height(Px(170)),
        Gap(Px(9)),
      ]),
      Style(".ticks", [MinWidth(Px(0))]),
    ]),
    MaxWidth(800, mobile_rules()),
    MaxWidth(550, [
      Style(".title", [ColumnGap(Px(9))]),
      Style(".local .icon, .axis span:nth-child(even)", [Display(None)]),
      Style("#updated", [FontSize(Px(12))]),
      Style(".product", [Right(Percent(2)), Width(Percent(45))]),
      Style("#feedback:not(:empty)", [
        FontSize(Px(11)),
        Padding(Spacing([4, 8])),
      ]),
      Style("#hostname, #uptime", [FontSize(Px(17))]),
      Style(".name", [Gap(Px(2))]),
      Style(".gauge", [FontSize(Px(12))]),
      Style(".allocation", [MarginInline(Px(0)), Gap(Percent(7))]),
      Style(".memory dl div", [Padding(Spacing([8, 0]))]),
      Style(".memory dl div:first-child", [PaddingBottom(Px(11))]),
      Style(".period button", [
        MinWidth(Auto),
        Padding(Spacing([0, 9])),
        FontSize(Px(12)),
      ]),
      Style(".legend", [Margin(Spacing([14, 0, 21])), FontSize(Px(12))]),
      Style(".chart", [Height(Px(152))]),
      Style(".bubble", [MinWidth(Px(90)), Padding(Px(8))]),
      Style(".bubble strong", [FontSize(Px(12))]),
    ]),
    MaxWidth(420, [Style(".local, .divider", [Display(None)])]),
    MaxWidth(374, [
      Style(".period button", [Padding(Spacing([0, 5]))]),
      Style("#percent", [FontSize(Px(21))]),
      Style(".name", [FlexWrap("wrap")]),
      Style(".memory dd, h2", [FontSize(Px(14))]),
      Style(".allocation", [Gap(Percent(5))]),
      Style(".gauge", [Width(Percent(35))]),
    ]),
  ]
}

///|
pub fn dashboard_css() -> String {
  let out = StringBuilder()
  for
    group in [
      theme_rules(),
      base_rules(),
      toolbar_rules(),
      overview_rules(),
      device_rules(),
      memory_rules(),
      trend_rules(),
      dialog_rules(),
      responsive_rules(),
    ] {
    for rule in group {
      rule.write(out)
    }
  }
  out.to_string()
}

///|
/// One shared gutter for the toolbar and all full-width dashboard sections.
fn mobile_rules() -> Array[Rule] {
  let gutter = 14
  [
    Style("body", [Background(Token(Surface))]),
    Style(".wrap", [Width(Percent(100))]),
    Style("header .wrap, .heading", [Padding(Spacing([0, gutter]))]),
    Style("header .wrap", [Height(Px(52))]),
    Style(".heading", [Margin(Spacing([12, 0]))]),
    Style("h1", [FontSize(Px(20))]),
    Style(".dashboard", [Gap(Px(0)), PaddingBottom(Px(10))]),
    Style(".dashboard:has(.interface)", [
      GridTemplateColumns("repeat(2,minmax(0,1fr))"),
    ]),
    Style(".card", [
      Padding(Spacing([14, gutter])),
      Border("0"),
      BorderTop("1px solid var(--border)"),
      BorderRadius(Px(0)),
      BoxShadow(Literal("none")),
      GridColumn("1 / -1"),
    ]),
    Style(".ports", [Gap(Px(6))]),
    Style(".interface", [
      GridColumn("auto"),
      Background(Token(Soft)),
      Padding(Spacing([12, gutter])),
    ]),
    Style(".interface + .interface", [BorderLeft("1px solid var(--border)")]),
    Style(".settings > .row", [Gap(Px(6))]),
    Style(".interface .row", [FlexWrap("wrap"), Gap(Px(3))]),
    Style(".interface h2", [FontSize(Px(14))]),
    Style(".interface span", [FontSize(Px(12))]),
    Style(".interface strong", [
      FontSize(Computed("clamp(15px,4.5vw,20px)")),
      LetterSpacing(Computed("-.35px")),
    ]),
    Style(".interface [id$='-flow']", [WhiteSpace("pre-line"), LineHeight(1.6)]),
    Style("#leases,#wifi-clients", [FontSize(Px(13)), LineHeight(1.7)]),
    Style(".settings", [Padding(Spacing([6, gutter]))]),
    Style(".wireless", [PaddingBottom(Px(13)), Gap(Px(2))]),
    Style(".wireless strong", [FontSize(Px(18))]),
    Style(".radio-meta", [Gap(Px(14))]),
    Style(".settings .editor-toggle", [
      Display(Flex),
      Color(Token(Accent)),
      Background(Literal("transparent")),
      MinHeight(Px(44)),
      MinWidth(Px(48)),
      Gap(Px(7)),
      Padding(Px(0)),
    ]),
    Style(".editor-toggle::after", [
      Content("\"\""),
      Width(Px(6)),
      Height(Px(6)),
      BorderLeft("2px solid currentColor"),
      BorderBottom("2px solid currentColor"),
      Transform("rotate(-45deg)"),
    ]),
    Style(".editor-toggle[aria-expanded=true]::after", [
      Transform("rotate(135deg)"),
    ]),
    Style(".settings .editor-toggle:disabled", [Display(None)]),
    Style(".settings:has([aria-expanded=false]) .editor", [Display(None)]),
    Style(".editor", [Padding(Spacing([12, 0])), Gap(Px(10))]),
    Style(".editor > label", [
      Display(Flex),
      AlignItems("center"),
      Gap(Px(6)),
      MinHeight(Px(40)),
    ]),
    Style(".editor .fields", [
      GridTemplateColumns("repeat(2,minmax(0,1fr))"),
      Gap(Px(10)),
    ]),
    Style(".editor .fields input", [
      FontSize(Px(16)),
      Width(Percent(100)),
      MinHeight(Px(44)),
    ]),
    Style(".editor .actions button", [MinHeight(Px(44)), Flex(1)]),
    Style(".editor .actions span:empty", [Display(None)]),
    Style("#wired-editor label:has(#set-lan)", [GridColumn("1 / -1")]),
    Style(".editor .fields label", [
      Display(Flex),
      FlexDirection("column"),
      JustifyContent(SpaceBetween),
    ]),
    Style(".editor .actions span:not(:empty)", [Width(Percent(100))]),
    Style(".device dl, .allocation", [Margin(Spacing([10, 0, 0]))]),
    Style(".gauge", [Width(Computed("min(32%,118px)"))]),
    Style(".product", [Width(Computed("min(42%,195px)"))]),
    Style(".memory dl div:first-child", [PaddingBottom(Px(9))]),
  ]
}

///|
fn transfer_rules() -> Array[Rule] {
  [
    Style(".transfer", [
      Display(Grid),
      Gap(Px(6)),
      MinWidth(Px(0)),
      OverflowWrap("anywhere"),
    ]),
    Style("#image-info", [FontSize(Px(13)), Color(Token(Sub))]),
    Style("#upload-progress, #bundle", [Width(Percent(100)), MinWidth(Px(0))]),
    Style(".file-picker", [
      Position(Relative),
      Padding(Px(10)),
      Border("1px solid var(--border)"),
      BorderRadius(Px(8)),
      MinWidth(Px(0)),
    ]),
    Style(".file-picker:focus-within", [Outline("3px solid var(--accent)")]),
    Style("#bundle", [
      Position(Absolute),
      Inset(Px(0)),
      Height(Percent(100)),
      Opacity(0.0),
      Cursor(Pointer),
    ]),
    Style("#bundle:disabled", [Cursor(Default)]),
  ]
}
