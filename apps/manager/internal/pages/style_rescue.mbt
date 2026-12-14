///|
/// Pre-boot pages carry their own CSS under the firmware response budget.
/// System theme selection needs no JavaScript or persistent preferences.
fn rescue_rules(writable : Bool) -> Array[Rule] {
  let rules : Array[Rule] = [
    ..theme_rules(system=true),
    Style("*", [BoxSizing("border-box")]),
    Style("body", [
      Margin(Auto),
      Width(Computed("min(600px,calc(100% - \{PHONE_GUTTER * 2}px))")),
      Background(Token(Page)),
      Color(Token(Text)),
      AccentColor(Token(Accent)),
      Font("15px/1.55 system-ui,sans-serif"),
      FontVariantNumeric("tabular-nums"),
      PaddingBottom(Computed("max(24px,env(safe-area-inset-bottom))")),
    ]),
    Style("header,.brand,.row", [
      Display(Flex),
      AlignItems("center"),
      JustifyContent(SpaceBetween),
      Gap(Px(8)),
    ]),
    Style("header", [MinHeight(Px(60)), BorderBottom(DIVIDER)]),
    Style(".brand", [
      FontWeight(720),
      FontSize(Px(18)),
      LetterSpacing(Computed("-.55px")),
    ]),
    Style(".brand img", [Width(Px(30)), Height(Px(30))]),
    DarkScheme([Style(".brand img", [Filter("brightness(0) invert(1)")])]),
    Style("a", [
      Color(Token(Accent)),
      Padding(Spacing([10, 0])),
      MinHeight(Px(TOUCH)),
      FontSize(Px(14)),
    ]),
    Style(":focus-visible,.file-picker:focus-within", [
      Outline("3px solid var(--accent)"),
      OutlineOffset(Px(2)),
    ]),
    Style("h1,dl,p,dd", [Margin(Px(0))]),
    Style("section", [Padding(Spacing([20, 0]))]),
    Style("h1", [
      MarginTop(Px(5)),
      FontSize(Computed("clamp(22px,5vw,27px)")),
      LineHeight(1.3),
    ]),
    Style("strong", [Color(Token(Accent)), FontSize(Px(14))]),
    Style(".row", [BorderTop(DIVIDER), Padding(Spacing([12, 0]))]),
    Style("dt,p", [Color(Token(Sub))]),
    Style("dd", [FontWeight(600), OverflowWrap("anywhere")]),
    Style("p", [BorderTop(DIVIDER), Padding(Spacing([14, 0])), FontSize(Px(14))]),
    Style("#activity:not(:empty)", [
      Display(Block),
      MarginTop(Px(10)),
      FontWeight(600),
      Color(Token(Accent)),
    ]),
    Style(
      "#activity:is([data-state=stale],[data-state=interrupted],[data-state=wrong_disk],[data-state=update_failed],[data-state=update_invalid])",
      [Color(Token(Warn))],
    ),
    Style("#write-progress", [
      Width(Percent(100)),
      AccentColor(Token(Secondary)),
    ]),
    Style("button", [
      MarginTop(Px(12)),
      MinHeight(Px(TOUCH)),
      Font("inherit"),
      FontWeight(600),
      Color(Token(Page)),
      Background(Token(Accent)),
      Border("0"),
      BorderRadius(Px(6)),
      Padding(Spacing([9, 14])),
      Cursor(Pointer),
    ]),
    Style("button:disabled", [
      Background(Token(Soft)),
      Color(Token(Muted)),
      Cursor(Default),
    ]),
    MaxWidth(480, [Style("button", [Width(Percent(100))])]),
  ]
  if writable {
    rules.append(transfer_rules())
    rules.append([
      Style(".operation", [Display(Grid), Gap(Px(12)), BorderTop(DIVIDER)]),
      Style("#approval", [
        MarginTop(Px(4)),
        Width(Percent(100)),
        MinHeight(Px(TOUCH)),
        Padding(Px(9)),
        Border("1px solid var(--control)"),
        BorderRadius(Px(6)),
        FontSize(Px(16)),
        Color(Token(Text)),
        Background(Token(Page)),
      ]),
      Style("label:has(#approve)", [
        Display(Flex),
        AlignItems("center"),
        Gap(Px(9)),
        MinHeight(Px(TOUCH)),
        Cursor(Pointer),
      ]),
      Style("#approve", [
        Margin(Px(0)),
        Width(Px(18)),
        Height(Px(18)),
        FlexShrink(0),
      ]),
      Style(".operation button", [Margin(Px(0))]),
      Style("#update-result:empty", [Display(None)]),
    ])
  }
  rules
}
