///|
fn dashboard_stylesheet(self : Styles) -> String {
  self.compile(
    colors=@design.colors,
    data_theme=true,
    [
      Global(@css.universal(), [BoxSizing(BorderBox)]),
      Global(@css.tag(Body), [
        Margin([Px(0)]),
        Background([Var(@design.c_page)]),
        Color(Var(@design.c_text)),
        Font([
          Px(14),
          LineHeight(Number(1.5)),
          Family([
            Named("-apple-system"),
            Named("BlinkMacSystemFont"),
            Named("Segoe UI"),
            Named("PingFang SC"),
            Named("Microsoft YaHei"),
            SystemUi,
            SansSerif,
          ]),
        ]),
        FontVariantNumeric(TabularNums),
        WebkitFontSmoothing(Antialiased),
        AccentColor(Var(@design.c_accent)),
      ]),
      Group(
        [
          @css.tag(H1),
          @css.tag(H2),
          @css.tag(Dl),
          @css.tag(Dd),
          @css.tag(P),
          @css.tag(Ul),
        ],
        [Margin([Px(0)])],
      ),
      Global(@css.tag(H1), [
        FontSize(Px(25)),
        FontWeight(680),
        LetterSpacing(Calc(Px(-50) / Number(100))),
      ]),
      Group([@css.tag(H2), @css.tag(Summary)], [
        FontSize(Px(17)),
        FontWeight(630),
        Gap([Px(9)]),
      ]),
      Global(@css.class_name("wrap"), [
        Width(Min([Px(1184), Percent(100) - Px(64)])),
        Margin([Auto]),
      ]),
      Global(@css.tag(Main), [
        PaddingBottom(Max([Px(32), Env(SafeAreaInsetBottom)])),
      ]),
      Global(@css.tag(Header), [
        BorderBottom([Px(1), Solid, Var(@design.c_border)]),
      ]),
      Global(@css.tag(Header).descendant(@css.class_name("wrap")), [
        MinHeight(Px(62)),
      ]),
      Group(
        [
          @css.class_name("row"),
          @css.class_name("brand"),
          @css.class_name("actions"),
          @css.selector(@design.scope_hint),
          @css.class_name("name"),
          @css.class_name("feed"),
          @css.id("live"),
          @css.tag(H2),
          @css.tag(Summary),
          @css.tag(Button),
          @css.class_name("legend"),
          @css.class_name("legend").descendant(@css.tag(Span)),
          @css.class_name("memory").descendant(@css.tag(Dt)),
          @css.class_name("reading"),
          @css.class_name("rate-label"),
          @css.class_name("reviews"),
          @css.class_name("review"),
        ],
        [..@design.centered_row],
      ),
      Group([@css.class_name("row"), @css.class_name("legend")], [
        JustifyContent(SpaceBetween),
        @design.field_gap,
      ]),
      Global(@css.class_name("brand"), [
        @design.field_gap,
        FontSize(Px(20)),
        FontWeight(720),
        LetterSpacing(Calc(Px(-65) / Number(100))),
      ]),
      Global(@css.class_name("brand").descendant(@css.tag(Img)), [
        Width(Px(32)),
        Height(Px(32)),
      ]),
      Global(
        @css.root()
        .attr_eq("data-theme", "dark")
        .descendant(@css.class_name("brand"))
        .descendant(@css.tag(Img)),
        [Filter([Brightness(0), Invert(1)])],
      ),
      Global(@css.class_name("icon"), [
        Width(Px(19)),
        Height(Px(19)),
        Stroke(Paint(CurrentColor)),
        Fill(None),
        StrokeWidth([Number(1.85)]),
        StrokeLinecap(Round),
        StrokeLinejoin(Round),
        FlexShrink(Number(0)),
      ]),
      Group(
        [
          @css.tag(H2).descendant(@css.class_name("icon")),
          @css.tag(Summary).descendant(@css.class_name("icon")),
        ],
        [Color(Var(@design.c_accent))],
      ),
      Global(@css.tag(Button), [
        Font([Inherit]),
        FontWeight(580),
        Inherit(Color),
        JustifyContent(Center),
        Padding([Px(0)]),
        Border([Zero]),
        Background([Transparent]),
        @design.control_radius,
        Cursor(Pointer),
        @design.control_height,
        MinWidth(Px(@design.TOUCH)),
      ]),
      Group(
        [
          @css.tag(Button),
          @css.tag(Input),
          @css.tag(Label),
          @css.tag(Summary),
          @css.attr("tabindex"),
          @css.tag(A),
        ],
        [ScrollMarginTop(Px(130))],
      ),
      Group(
        [
          @css.universal().focus_visible(),
          @css.class_name("file-picker").focus_within(),
        ],
        [Outline([Px(3), Solid, Var(@design.c_accent)]), OutlineOffset(Px(2))],
      ),
      Global(@css.tag(Button).disabled(), [
        Cursor(Default),
        Opacity(Number(0.55)),
      ]),
      Group([@css.tag(Button).enabled().hover(), @css.tag(Summary).hover()], [
        Background([Var(@design.c_soft)]),
        Color(Var(@design.c_accent)),
      ]),
      Group([@css.tag(Dialog), @css.attr("popover")], [
        @design.subtle_border,
        BorderRadius([Px(12)]),
        Background([Var(@design.c_surface)]),
        Color(Var(@design.c_text)),
      ]),
      Media(PrefersReducedMotion(NoPreference), [
        Global(@css.tag(Button), [
          Transition([On(BackgroundColor, Ms(150)), On(Color, Ms(150))]),
        ]),
        Global(@css.id("bar"), [Transition([On(StrokeDasharray, Ms(350))])]),
        Global(@css.tag(Button).active(), [Transform([TranslateY(Px(1))])]),
      ]),
      Global(
        @css.selector(@design.scope_hint).descendant(@css.class_name("icon")),
        [Width(Px(16))],
      ),
      ..self.includes(),
      Global(@css.id("language"), [@design.caption, FontWeight(650)]),
      Global(@css.class_name("heading"), [
        Position(Sticky),
        Top(Px(0)),
        Background([Var(@design.c_page)]),
        ZIndex(Integer(3)),
        BorderBottom([Px(1), Solid, Var(@design.c_border)]),
      ]),
      Global(@css.class_name("heading").child(@css.class_name("row")), [
        MinHeight(Px(66)),
        FlexWrap(Wrap),
        Padding([Px(7), Px(0)]),
      ]),
      Global(@css.class_name("feed"), [
        Color(Var(@design.c_muted)),
        Gap([Px(9)]),
        @design.caption,
        FlexWrap(Wrap),
      ]),
      Global(@css.id("live"), [
        Color(Var(@design.c_positive)),
        Gap([Px(7)]),
        FontWeight(600),
      ]),
      Group([@css.id("live").before(), @css.class_name("review").before()], [
        Content(Text("")),
        Width(Px(7)),
        Height(Px(7)),
        BorderRadius([Percent(50)]),
        Background([CurrentColor]),
      ]),
      Group(
        [
          @css.id("status")
          .not([@css.attr_eq("data-state", "fresh")])
          .descendant(@css.id("live")),
          @css.id("feedback").empty(),
          @css.class_name("review"),
          @css.class_name("reviews").not([
            @css.has([@css.attr_eq("data-state", "pending")]),
          ]),
          @css.id("status")
          .not([@css.attr_eq("data-state", "fresh")])
          .descendant(@css.class_name("reviews")),
        ],
        [Display(None)],
      ),
      Global(@css.id("feedback").not([@css.universal().empty()]), [
        Color(Var(@design.c_warn)),
        FontWeight(600),
      ]),
      Group(
        [
          @css.id("controller").empty(),
          @css.id("storage").empty(),
          @css.id("status")
          .not([@css.attr_eq("data-state", "fresh")])
          .descendant(@css.is_any([@css.id("controller"), @css.id("storage")])),
        ],
        [Display(None)],
      ),
      Group([@css.id("controller"), @css.id("storage")], [
        Background([Var(@design.c_negative)]),
        Color(Var(@design.c_warn)),
        FontWeight(600),
        Padding([Px(8), Px(10)]),
      ]),
      Global(@css.id("storage").attr_eq("data-state", "restored"), [
        Background([Var(@design.c_page)]),
        Color(Var(@design.c_positive)),
      ]),
      Global(
        @css.id("status")
        .not([@css.attr_eq("data-state", "fresh")])
        .adjacent(@css.class_name("dashboard"))
        .descendant(
          @css.is_any([
            @css.class_name("interface"),
            @css.class_name("wireless").child(@css.tag(Strong)),
            @css.id("wifi-state"),
            @css.class_name("traffic"),
            @css.class_name("plot"),
            @css.id("bar"),
          ]),
        ),
        [Filter([Grayscale(1)])],
      ),
      Global(@css.class_name("reviews"), [
        Background([Var(@design.c_negative)]),
        FlexWrap(Wrap),
        Gap([Px(10)]),
      ]),
      Global(@css.class_name("review").attr_eq("data-state", "pending"), [
        Display(Flex),
        Color(Var(@design.c_warn)),
        Gap([Px(7)]),
        FontWeight(600),
        @design.control_height,
        Padding([Px(0), Px(8)]),
        @design.caption,
      ]),
      Global(@css.class_name("review").descendant(@css.class_name("icon")), [
        Width(Px(15)),
        Height(Px(15)),
      ]),
      Group(
        [
          @css.class_name("dashboard"),
          @css.class_name("network"),
          @css.class_name("resources"),
        ],
        [
          Display(Grid),
          GridTemplateColumns([Repeat(2, [MinMax(Zero, Fr(1))])]),
          ColumnGap(Px(32)),
          AlignItems(Start),
        ],
      ),
      Global(@css.class_name("console"), [
        GridTemplateColumns([MinMax(Zero, Fr(1.75)), MinMax(Px(320), Fr(1))]),
        ColumnGap(Clamp(Px(28), Vw(4), Px(64))),
      ]),
      Global(@css.class_name("network"), [ColumnGap(Px(0)), AlignItems(Stretch)]),
      Global(@css.class_name("card"), [
        MinWidth(Px(0)),
        Padding([Px(20), Px(0)]),
      ]),
      Group(
        [
          @css.class_name("leases"),
          @css.class_name("traffic"),
          @css.class_name("settings"),
          @css.class_name("card").only_child(),
          @css.id("resources"),
        ],
        [GridColumn(Full)],
      ),
      Global(@css.class_name("controls"), [
        GridRow(Span(2)),
        Display(Flex),
        FlexDirection(Column),
        MinWidth(Px(0)),
      ]),
      Global(@css.class_name("network-details"), [MinWidth(Px(0))]),
      Global(
        @css.class_name("controls").descendant(@css.class_name("device")),
        [Order(Integer(-1))],
      ),
      Group(
        [
          @css.class_name("controls").descendant(@css.class_name("settings")),
          @css.class_name("interface"),
          @css.class_name("leases"),
          @css.class_name("trend"),
          @css.id("resources"),
        ],
        [BorderTop([Px(1), Solid, Var(@design.c_border)])],
      ),
      Global(@css.id("resources"), [MarginTop(Px(8))]),
      Global(@css.tag(Summary), [
        ListStyle(None),
        Cursor(Pointer),
        MinHeight(Px(56)),
      ]),
      Global(
        @css.tag(Summary).descendant(@css.class_name("icon").last_child()),
        [MarginInline([Auto, Px(0)])],
      ),
      Group(
        [
          @css.tag(Details)
          .attr("open")
          .child(@css.tag(Summary))
          .descendant(@css.class_name("icon").last_child()),
          @css.class_name("editor-toggle")
          .attr_eq("aria-expanded", "true")
          .descendant(@css.class_name("icon")),
        ],
        [Transform([Rotate(Deg(180))])],
      ),
      Global(@css.class_name("resources"), [
        GridTemplateColumns([MinMax(Px(320), Fr(1)), MinMax(Zero, Fr(1.65))]),
      ]),
      Global(
        @css.class_name("resources").descendant(@css.class_name("trend")),
        [GridColumn(Auto), BorderTop([Zero])],
      ),
      ..traffic_rules(),
      ..network_rules(),
      ..settings_rules(),
      ..transfer_rules,
      ..system_rules(),
      ..responsive_rules(),
      Group([@css.id("cursor"), @css.id("traffic-cursor")], [
        Left(Calc(AttrNumber("data-x", 0.0) * Percent(1))),
      ]),
      Group([@css.id("latest"), @css.id("cursor").before()], [
        Top(Calc(AttrNumber("data-y", 0.0) * Percent(1))),
      ]),
    ],
  ) catch {
    err => abort(err.to_string())
  }
}
