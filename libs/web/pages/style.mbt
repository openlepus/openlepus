///|
/// One edge inset per surface. See docs/interface.md for the layout and
/// interaction rules shared with the pre-boot page.
const PHONE_GUTTER = 12

///|
const COMPACT_WIDTH = 800

///|
const TOUCH = 44

///|
const DIVIDER = "1px solid var(--border)"

///|
fn theme_rules(system~ : Bool = false) -> Array[Rule] {
  let palette : Array[(ThemeToken, String, String)] = [
    (Page, "#fff", "#0b101a"),
    (Surface, "#fff", "#101925"),
    (Text, "#111b31", "#edf3ff"),
    (Sub, "#44536d", "#b9c7de"),
    (Muted, "#596980", "#9cacc4"),
    (Border, "#dce3ee", "#29364a"),
    (Grid, "#dce5f1", "#2b394f"),
    (Soft, "#f2f6fb", "#192638"),
    (Accent, "#3543e9", "#95adff"),
    (Secondary, "#007e78", "#47dfc4"),
    (Positive, "#007555", "#57e4ae"),
    (Control, "#7f90a7", "#657a98"),
    (Track, "#c2cfef", "#435579"),
    (Dots, "#acbee4", "#465f8e"),
    (Glow, "#e7edff", "#17284a"),
    (Warn, "#914206", "#ffc482"),
    (Negative, "#fff4df", "#342617"),
  ]
  let light : Array[Declaration] = [ColorScheme("light")]
  let dark : Array[Declaration] = [ColorScheme("dark")]
  for (token, day, night) in palette {
    light.push(Variable(token, day))
    dark.push(Variable(token, night))
  }
  // Respect the device setting on the first paint, before Wasm loads.
  let initial = if system { ":root" } else { ":root:not([data-theme])" }
  let rules : Array[Rule] = [
    Style(":root", light),
    DarkScheme([Style(initial, dark)]),
  ]
  if !system {
    rules.push(Style(":root[data-theme=dark]", dark))
  }
  rules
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
        "14px/1.5 -apple-system,BlinkMacSystemFont,\"Segoe UI\",\"PingFang SC\",\"Microsoft YaHei\",system-ui,sans-serif",
      ),
      FontVariantNumeric("tabular-nums"),
      WebkitFontSmoothing("antialiased"),
      AccentColor(Token(Accent)),
    ]),
    Style("h1,h2,dl,dd,p,ul", [Margin(Px(0))]),
    Style("h1", [
      FontSize(Px(25)),
      FontWeight(680),
      LetterSpacing(Computed("-.5px")),
    ]),
    Style("h2,summary", [FontSize(Px(17)), FontWeight(630), Gap(Px(9))]),
    Style(".wrap", [
      Width(Computed("min(1184px,calc(100% - 64px))")),
      Margin(Auto),
    ]),
    Style("main", [
      PaddingBottom(Computed("max(32px,env(safe-area-inset-bottom))")),
    ]),
    Style("header", [BorderBottom(DIVIDER)]),
    Style("header .wrap", [MinHeight(Px(62))]),
    Style(
      ".row,.brand,.actions,.local,.name,.feed,#live,h2,summary,button,.legend,.legend span,.memory dt,.reading,.rate-label,.reviews,.review",
      [Display(Flex), AlignItems("center")],
    ),
    Style(".row,.legend", [JustifyContent(SpaceBetween), Gap(Px(8))]),
    Style(".brand", [
      Gap(Px(8)),
      FontSize(Px(20)),
      FontWeight(720),
      LetterSpacing(Computed("-.65px")),
    ]),
    Style(".brand img", [Width(Px(32)), Height(Px(32))]),
    Style(":root[data-theme=dark] .brand img", [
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
    Style("h2 .icon,summary .icon", [Color(Token(Accent))]),
    Style("button", [
      Font("inherit"),
      FontWeight(580),
      Color(Literal("inherit")),
      JustifyContent(Center),
      Padding(Px(0)),
      Border("0"),
      Background(Literal("transparent")),
      BorderRadius(Px(6)),
      Cursor(Pointer),
      MinHeight(Px(TOUCH)),
      MinWidth(Px(TOUCH)),
    ]),
    Style("button,input,label,summary,[tabindex],a", [ScrollMarginTop(Px(130))]),
    Style(":focus-visible,.file-picker:focus-within", [
      Outline("3px solid var(--accent)"),
      OutlineOffset(Px(2)),
    ]),
    Style("button:disabled", [Cursor(Default), Opacity(0.55)]),
    Style("button:enabled:hover,summary:hover", [
      Background(Token(Soft)),
      Color(Token(Accent)),
    ]),
    Style("dialog,[popover]", [
      Border(DIVIDER),
      BorderRadius(Px(12)),
      Background(Token(Surface)),
      Color(Token(Text)),
    ]),
    MotionAllowed([
      Style("button", [Transition("background-color .15s,color .15s")]),
      Style("#bar", [Transition("stroke-dasharray .35s")]),
      Style("button:active", [Transform("translateY(1px)")]),
    ]),
  ]
}

///|
fn toolbar_rules() -> Array[Rule] {
  [
    Style(".local", [Gap(Px(6)), FontSize(Px(13)), Color(Token(Sub))]),
    Style(".local .icon", [Width(Px(16))]),
    Style(".divider", [
      Height(Px(18)),
      Width(Px(1)),
      Background(Token(Border)),
      Margin(Spacing([0, 8, 0, 16])),
    ]),
    Style(".icon-btn", [Width(Px(TOUCH)), Height(Px(TOUCH)), Color(Token(Sub))]),
    Style("#language", [FontSize(Px(13)), FontWeight(650)]),
    Style(".heading", [
      Position(Sticky),
      Top(Px(0)),
      Background(Token(Page)),
      ZIndex(3),
      BorderBottom(DIVIDER),
    ]),
    Style(".heading>.row", [
      MinHeight(Px(66)),
      FlexWrap("wrap"),
      Padding(Spacing([7, 0])),
    ]),
    Style(".feed", [
      Color(Token(Muted)),
      Gap(Px(9)),
      FontSize(Px(13)),
      FlexWrap("wrap"),
    ]),
    Style("#live", [Color(Token(Positive)), Gap(Px(7)), FontWeight(600)]),
    Style("#live::before,.review::before", [
      Content("\"\""),
      Width(Px(7)),
      Height(Px(7)),
      BorderRadius(Percent(50)),
      Background(Literal("currentColor")),
    ]),
    Style(
      "#status:not([data-state=fresh]) #live,#feedback:empty,.review,.reviews:not(:has([data-state=pending])),#status:not([data-state=fresh]) .reviews",
      [Display(None)],
    ),
    Style("#feedback:not(:empty)", [Color(Token(Warn)), FontWeight(600)]),
    Style(
      "#controller:empty,#storage:empty,#status:not([data-state=fresh]) :is(#controller,#storage)",
      [Display(None)],
    ),
    Style("#controller,#storage", [
      Background(Token(Negative)),
      Color(Token(Warn)),
      FontWeight(600),
      Padding(Spacing([8, 10])),
    ]),
    Style("#storage[data-state=restored]", [
      Background(Token(Page)),
      Color(Token(Positive)),
    ]),
    Style(
      "#status:not([data-state=fresh]) + .dashboard :is(.interface,.wireless>strong,#wifi-state,.traffic,.plot,#bar)",
      [Filter("grayscale(1)")],
    ),
    Style(".reviews", [
      Background(Token(Negative)),
      FlexWrap("wrap"),
      Gap(Px(10)),
    ]),
    Style(".review[data-state=pending]", [
      Display(Flex),
      Color(Token(Warn)),
      Gap(Px(7)),
      FontWeight(600),
      MinHeight(Px(TOUCH)),
      Padding(Spacing([0, 8])),
      FontSize(Px(13)),
    ]),
    Style(".review .icon", [Width(Px(15)), Height(Px(15))]),
  ]
}

///|
fn layout_rules() -> Array[Rule] {
  let pair = "repeat(2,minmax(0,1fr))"
  [
    Style(".dashboard,.network,.resources", [
      Display(Grid),
      GridTemplateColumns(pair),
      ColumnGap(Px(32)),
      AlignItems("start"),
    ]),
    Style(".console", [
      GridTemplateColumns("minmax(0,1.75fr) minmax(320px,1fr)"),
      ColumnGap(Computed("clamp(28px,4vw,64px)")),
    ]),
    Style(".network", [ColumnGap(Px(0)), AlignItems("stretch")]),
    Style(".card", [MinWidth(Px(0)), Padding(Spacing([20, 0]))]),
    Style(".leases,.traffic,.settings,.card:only-child,#resources", [
      GridColumn("1/-1"),
    ]),
    Style(".controls", [
      GridRow("span 2"),
      Display(Flex),
      FlexDirection("column"),
      MinWidth(Px(0)),
    ]),
    Style(".network-details", [MinWidth(Px(0))]),
    Style(".controls .device", [Order(-1)]),
    Style(".controls .settings,.interface,.leases,.trend,#resources", [
      BorderTop(DIVIDER),
    ]),
    Style("#resources", [MarginTop(Px(8))]),
    Style("summary", [ListStyle("none"), Cursor(Pointer), MinHeight(Px(56))]),
    Style("summary .icon:last-child", [MarginInline(Computed("auto 0"))]),
    Style(
      "details[open]>summary .icon:last-child,.editor-toggle[aria-expanded=true] .icon",
      [Transform("rotate(180deg)")],
    ),
    Style(".resources", [
      GridTemplateColumns("minmax(320px,1fr) minmax(0,1.65fr)"),
    ]),
    Style(".resources .trend", [GridColumn("auto"), BorderTop("0")]),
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
      layout_rules(),
      traffic_rules(),
      network_rules(),
      form_rules(),
      transfer_rules(),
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
