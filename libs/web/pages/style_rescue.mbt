///|
fn rescue_styles(writable : Bool) -> @css.Stylesheet {
  [
    Global(@css.root(), [ColorScheme(Light)]),
    Media(PrefersColorScheme(Dark), [Global(@css.root(), [ColorScheme(Dark)])]),
    Global(@css.universal(), [BoxSizing(BorderBox)]),
    Global(@css.tag(Body), [
      Margin([Auto]),
      Width(Min([Px(600), Percent(100) - Px(24)])),
      Background([Var(@design.c_page)]),
      Color(Var(@design.c_text)),
      AccentColor(Var(@design.c_accent)),
      Font([Px(15), LineHeight(Number(1.55)), Family([SystemUi, SansSerif])]),
      FontVariantNumeric(TabularNums),
      PaddingBottom(Max([Px(24), Env(SafeAreaInsetBottom)])),
    ]),
    Group(
      [@css.tag(Header), @css.class_name("brand"), @css.class_name("row")],
      [
        Display(Flex),
        AlignItems(Center),
        JustifyContent(SpaceBetween),
        @design.field_gap,
      ],
    ),
    Global(@css.tag(Header), [
      MinHeight(Px(60)),
      BorderBottom([Px(1), Solid, Var(@design.c_border)]),
    ]),
    Global(@css.class_name("brand"), [
      FontWeight(720),
      FontSize(Px(18)),
      LetterSpacing(Calc(Px(-55) / Number(100))),
    ]),
    Global(@css.class_name("brand").descendant(@css.tag(Img)), [
      Width(Px(30)),
      Height(Px(30)),
    ]),
    Media(PrefersColorScheme(Dark), [
      Global(@css.class_name("brand").descendant(@css.tag(Img)), [
        Filter([Brightness(0), Invert(1)]),
      ]),
    ]),
    Global(@css.tag(A), [
      Color(Var(@design.c_accent)),
      Padding([Px(10), Px(0)]),
      @design.control_height,
      FontSize(Px(14)),
    ]),
    Group(
      [
        @css.universal().focus_visible(),
        @css.class_name("file-picker").focus_within(),
      ],
      [Outline([Px(3), Solid, Var(@design.c_accent)]), OutlineOffset(Px(2))],
    ),
    Group([@css.tag(H1), @css.tag(Dl), @css.tag(P), @css.tag(Dd)], [
      Margin([Px(0)]),
    ]),
    Global(@css.tag(Section), [Padding([Px(20), Px(0)])]),
    Global(@css.tag(H1), [
      MarginTop(Px(5)),
      FontSize(Clamp(Px(22), Vw(5), Px(27))),
      LineHeight(Number(1.3)),
    ]),
    Global(@css.tag(Strong), [Color(Var(@design.c_accent)), FontSize(Px(14))]),
    Global(@css.class_name("row"), [
      BorderTop([Px(1), Solid, Var(@design.c_border)]),
      Padding([Px(12), Px(0)]),
    ]),
    Group([@css.tag(Dt), @css.tag(P)], [Color(Var(@design.c_sub))]),
    Global(@css.tag(Dd), [FontWeight(600), OverflowWrap(Anywhere)]),
    Global(@css.tag(P), [
      BorderTop([Px(1), Solid, Var(@design.c_border)]),
      Padding([Px(14), Px(0)]),
      FontSize(Px(14)),
    ]),
    Global(@css.id("activity").not([@css.universal().empty()]), [
      Display(Block),
      MarginTop(Px(10)),
      FontWeight(600),
      Color(Var(@design.c_accent)),
    ]),
    Global(
      @css.id("activity").is_any([
        @css.attr_eq("data-state", "stale"),
        @css.attr_eq("data-state", "interrupted"),
        @css.attr_eq("data-state", "wrong_disk"),
        @css.attr_eq("data-state", "update_failed"),
        @css.attr_eq("data-state", "update_invalid"),
      ]),
      [Color(Var(@design.c_warn))],
    ),
    Global(@css.id("write-progress"), [
      Width(Percent(100)),
      AccentColor(Var(@design.c_secondary)),
    ]),
    Global(@css.tag(Button), [
      MarginTop(Px(12)),
      @design.control_height,
      Font([Inherit]),
      FontWeight(600),
      Color(Var(@design.c_page)),
      Background([Var(@design.c_accent)]),
      Border([Zero]),
      @design.control_radius,
      Padding([Px(9), Px(14)]),
      Cursor(Pointer),
    ]),
    Global(@css.tag(Button).disabled(), [
      Background([Var(@design.c_soft)]),
      Color(Var(@design.c_muted)),
      Cursor(Default),
    ]),
    Media(MaxWidth(Px(480)), [Global(@css.tag(Button), [Width(Percent(100))])]),
    ..if writable {
      writable_styles()
    } else {
      []
    },
  ]
}

///|
fn writable_styles() -> @css.Stylesheet {
  [
    ..transfer_rules,
    Global(@css.class_name("operation"), [
      Display(Grid),
      Gap([Px(12)]),
      BorderTop([Px(1), Solid, Var(@design.c_border)]),
    ]),
    Global(@css.id("approval"), [
      MarginTop(Px(4)),
      Width(Percent(100)),
      @design.control_height,
      Padding([Px(9)]),
      Border([Px(1), Solid, Var(@design.c_control)]),
      @design.control_radius,
      FontSize(Px(16)),
      Color(Var(@design.c_text)),
      Background([Var(@design.c_page)]),
    ]),
    Global(@css.tag(Label).has([@css.id("approve")]), [
      Display(Flex),
      AlignItems(Center),
      Gap([Px(9)]),
      @design.control_height,
      Cursor(Pointer),
    ]),
    Global(@css.id("approve"), [
      Margin([Px(0)]),
      Width(Px(18)),
      Height(Px(18)),
      FlexShrink(Number(0)),
    ]),
    Global(@css.class_name("operation").descendant(@css.tag(Button)), [
      Margin([Px(0)]),
    ]),
    Global(@css.id("update-result").empty(), [Display(None)]),
  ]
}
