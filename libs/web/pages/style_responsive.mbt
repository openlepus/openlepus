///|
fn responsive_rules() -> @css.Stylesheet {
  [
    Media(MaxWidth(Px(1040)), [
      Global(@css.class_name("wrap"), [Width(Calc(Percent(100) - Px(40)))]),
      Global(@css.class_name("console"), [ColumnGap(Px(24))]),
      Global(@css.class_name("interface").child(@css.class_name("row")), [
        AlignItems(FlexStart),
        FlexDirection(Column),
        Gap([Px(3)]),
      ]),
      Global(
        @css.class_name("interface").has([
          @css.adjacent(@css.class_name("interface")),
        ]),
        [Padding([Px(16), Px(12), Px(16), Px(0)])],
      ),
      Global(
        @css.class_name("interface").adjacent(@css.class_name("interface")),
        [Padding([Px(16), Px(0), Px(16), Px(12)])],
      ),
      Global(@css.class_name("interface").descendant(@css.tag(Strong)), [
        FontSize(Px(18)),
      ]),
      Global(@css.class_name("memory").descendant(@css.tag(Dd)), [
        FontSize(Px(15)),
      ]),
      Global(@css.id("percent"), [FontSize(Px(25))]),
      Group([@css.id("hostname"), @css.id("uptime")], [FontSize(Px(18))]),
      Global(@css.class_name("name"), [Gap([Px(0)])]),
      Global(@css.class_name("allocation"), [
        MarginInline([Px(0)]),
        Gap([Percent(6)]),
      ]),
    ]),
    Media(MaxWidth(Px(800)), [
      Global(@css.class_name("wrap"), [Width(Calc(Percent(100) - Px(24)))]),
      Global(@css.tag(Header).descendant(@css.class_name("wrap")), [
        MinHeight(Px(52)),
      ]),
      Global(@css.class_name("brand"), [FontSize(Px(18)), Gap([Px(6)])]),
      Global(@css.class_name("brand").descendant(@css.tag(Img)), [
        Width(Px(29)),
        Height(Px(29)),
      ]),
      Global(@css.class_name("heading").child(@css.class_name("row")), [
        MinHeight(Px(50)),
        Gap([Px(1), Px(8)]),
      ]),
      Global(@css.tag(H1), [FontSize(Px(20))]),
      Group([@css.tag(H2), @css.tag(Summary)], [FontSize(Px(16)), Gap([Px(7)])]),
      Global(@css.tag(H2).descendant(@css.class_name("icon")), [
        Width(Px(18)),
        Height(Px(18)),
      ]),
      Group([@css.class_name("dashboard"), @css.class_name("resources")], [
        GridTemplateColumns([MinMax(Zero, Fr(1))]),
        Gap([Px(0)]),
      ]),
      Global(
        @css.class_name("dashboard").has([
          @css.child(@css.class_name("interface")),
        ]),
        [GridTemplateColumns([Repeat(2, [MinMax(Zero, Fr(1))])])],
      ),
      Global(
        @css.class_name("dashboard").child(
          @css.class_name("card").not([@css.class_name("interface")]),
        ),
        [GridColumn(Full)],
      ),
      Global(@css.class_name("controls"), [GridRow(Auto)]),
      Global(
        @css.class_name("controls").descendant(@css.class_name("device")),
        [Order(Integer(0)), BorderTop([Px(1), Solid, Var(@design.c_border)])],
      ),
      Global(@css.class_name("traffic"), [Padding([Px(2), Px(0), Px(12)])]),
      Global(@css.class_name("rates"), [Margin([Px(1), Px(0), Px(17)])]),
      Global(@css.class_name("reading").descendant(@css.tag(Strong)), [
        FontSize(Clamp(Px(27), Vw(7.7), Px(36))),
      ]),
      Global(@css.class_name("reading"), [Gap([Px(5)])]),
      Group(
        [
          @css.class_name("reading").descendant(@css.tag(Span)),
          @css.class_name("rate-label"),
        ],
        [@design.caption],
      ),
      Global(@css.id("traffic-plot"), [Height(Clamp(Px(80), Vh(12), Px(132)))]),
      Global(@css.class_name("traffic-axis"), [MarginTop(Px(5))]),
      Group(
        [
          @css.class_name("leases"),
          @css.class_name("device"),
          @css.class_name("memory"),
          @css.class_name("trend"),
        ],
        [Padding([Px(14), Px(0)])],
      ),
      Global(@css.class_name("leases"), [Gap([Px(3)]), PaddingBottom(Px(6))]),
      Global(@css.id("leases").descendant(@css.tag(Li)), [
        Padding([Px(8), Px(0)]),
      ]),
      Global(@css.class_name("settings"), [
        Padding([Px(5), Px(0)]),
        Gap([Px(1)]),
      ]),
      Global(@css.id("wifi-name"), [FontSize(Px(18))]),
      Group(
        [
          @css.class_name("controls")
          .descendant(@css.class_name("device"))
          .descendant(@css.tag(Dl)),
          @css.class_name("allocation"),
        ],
        [Margin([Px(8), Px(0), Px(0)])],
      ),
      Global(@css.class_name("product"), [
        Right(Percent(2)),
        Width(Min([Percent(42), Px(206)])),
      ]),
      Global(@css.class_name("name"), [Margin([Px(0), Px(0), Px(7)])]),
      Global(@css.class_name("device").descendant(@css.tag(Dl)), [
        MarginTop(Px(12)),
      ]),
      Global(@css.tag(Dt), [@design.caption]),
      Global(@css.class_name("gauge"), [
        Width(Min([Percent(32), Px(118)])),
        FontSize(Px(12)),
      ]),
      Global(
        @css.class_name("memory")
        .descendant(@css.tag(Dl))
        .descendant(@css.tag(Div)),
        [Padding([Px(8), Px(0)])],
      ),
      Global(
        @css.class_name("memory")
        .descendant(@css.tag(Dl))
        .descendant(@css.tag(Div).first_child()),
        [PaddingBottom(Px(9))],
      ),
      Global(
        @css.class_name("resources").descendant(@css.class_name("trend")),
        [BorderTop([Px(1), Solid, Var(@design.c_border)])],
      ),
      Global(@css.class_name("trend").child(@css.class_name("row")), [
        FlexWrap(Wrap),
      ]),
      Global(@css.class_name("segments").descendant(@css.tag(Button)), [
        MinWidth(Px(@design.TOUCH)),
        Padding([Px(0), Px(9)]),
        FontSize(Px(12)),
      ]),
      Global(@css.class_name("legend"), [
        Margin([Px(12), Px(0), Px(20)]),
        FontSize(Px(12)),
      ]),
      Global(@css.class_name("chart"), [
        Height(Px(158)),
        FontSize(Px(11)),
        MarginRight(Px(5)),
        Gap([Px(9)]),
      ]),
      Global(@css.class_name("ticks"), [MinWidth(Px(0))]),
      Global(@css.class_name("bubble"), [MinWidth(Px(90)), Padding([Px(8)])]),
      Global(@css.class_name("bubble").descendant(@css.tag(Strong)), [
        FontSize(Px(12)),
      ]),
    ]),
    Media(MaxWidth(Px(550)), [
      Global(@css.class_name("interface").descendant(@css.class_name("row")), [
        FlexDirection(Row),
        AlignItems(Center),
      ]),
      Global(
        @css.class_name("interface")
        .descendant(@css.class_name("row"))
        .descendant(@css.class_name("icon")),
        [Width(Px(16))],
      ),
      Global(@css.class_name("interface").descendant(@css.tag(H2)), [
        Gap([Px(4)]),
      ]),
      Group(
        [
          @css.selector(@design.scope_hint),
          @css.selector(@design.separator),
          @css.class_name("axis").descendant(@css.tag(Span).nth_child(2, 0)),
        ],
        [Display(None)],
      ),
      Global(@css.class_name("feed"), [FontSize(Px(12)), Gap([Px(7)])]),
      Global(@css.class_name("reviews"), [Gap([Px(2)])]),
      Global(@css.class_name("review").attr_eq("data-state", "pending"), [
        Padding([Px(0), Px(5)]),
        Gap([Px(5)]),
      ]),
      Group([@css.id("hostname"), @css.id("uptime")], [FontSize(Px(17))]),
      Global(@css.class_name("interface").descendant(@css.tag(H2)), [
        FontSize(Px(14)),
      ]),
      Global(@css.class_name("interface").descendant(@css.tag(Strong)), [
        FontSize(Clamp(Px(15), Vw(4.4), Px(20))),
      ]),
      Global(@css.class_name("interface"), [Gap([Px(4)])]),
      Global(@css.class_name("interface").descendant(@css.tag(Span)), [
        FontSize(Px(12)),
      ]),
      Global(@css.class_name("evidence"), [FontSize(Px(12))]),
      Global(
        @css.class_name("interface").has([
          @css.adjacent(@css.class_name("interface")),
        ]),
        [Padding([Px(12), Px(8), Px(12), Px(0)])],
      ),
      Global(
        @css.class_name("interface").adjacent(@css.class_name("interface")),
        [Padding([Px(12), Px(0), Px(12), Px(10)])],
      ),
    ]),
    Media(MaxWidth(Px(420)), [
      Global(
        @css.universal()
        .lang(En)
        .descendant(@css.class_name("interface"))
        .descendant(@css.class_name("row")),
        [FlexDirection(Column), AlignItems(FlexStart)],
      ),
    ]),
    Media(MaxWidth(Px(374)), [
      Global(@css.class_name("interface").descendant(@css.class_name("row")), [
        FlexDirection(Column),
        AlignItems(FlexStart),
      ]),
      Global(@css.class_name("brand"), [FontSize(Px(16))]),
      Global(@css.tag(H1), [FontSize(Px(18))]),
      Global(@css.class_name("fields"), [
        GridTemplateColumns([MinMax(Zero, Fr(1))]),
      ]),
      Global(@css.class_name("segments").descendant(@css.tag(Button)), [
        Padding([Px(0), Px(5)]),
      ]),
      Global(@css.id("percent"), [FontSize(Px(21))]),
      Global(
        @css.id("leases")
        .descendant(@css.tag(Li))
        .child(@css.universal().nth_child(1, 3)),
        [FontSize(Px(12))],
      ),
      Global(@css.class_name("reading").descendant(@css.tag(Span)), [
        FontSize(Px(12)),
      ]),
      Group(
        [@css.class_name("memory").descendant(@css.tag(Dd)), @css.tag(H2)],
        [FontSize(Px(14))],
      ),
      Global(@css.class_name("allocation"), [Gap([Percent(5)])]),
    ]),
  ]
}
