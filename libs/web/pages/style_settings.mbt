///|
fn settings_rules() -> @css.Stylesheet {
  [
    Global(@css.class_name("settings"), [
      Display(Grid),
      Gap([Px(4)]),
      Padding([Px(10), Px(0)]),
    ]),
    Group([@css.id("dhcp-status"), @css.id("reservations")], [
      Display(Grid),
      Gap([Px(5)]),
      MinWidth(Px(0)),
      OverflowWrap(Anywhere),
    ]),
    Group(
      [@css.id("dhcp-status"), @css.id("reservations").child(@css.tag(Span))],
      [@design.caption, Color(Var(@design.c_sub))],
    ),
    Group(
      [
        @css.id("dhcp-status").attr_eq("data-state", "absent"),
        @css.id("dhcp-status").descendant(@css.tag(Span).empty()),
        @css.id("reservations").attr_eq("data-state", "absent"),
      ],
      [Display(None)],
    ),
    Group(
      [
        @css.id("lease-storage").not([@css.attr_eq("data-state", "ready")]),
        @css.id("pool-conflict"),
        @css.id("pool-empty"),
      ],
      [Color(Var(@design.c_warn))],
    ),
    Global(@css.id("reservations"), [
      BorderTop([Px(1), Solid, Var(@design.c_border)]),
      PaddingTop(Px(12)),
      @design.field_gap,
    ]),
    Global(@css.id("reservation-list"), [ListStyle(None), Padding([Px(0)])]),
    Global(@css.id("reservation-list").empty(), [Display(None)]),
    Global(
      @css.id("reservations")
      .attr_eq("data-state", "saved")
      .descendant(@css.id("add-reservation")),
      [Display(None)],
    ),
    Global(@css.id("reservation-list").descendant(@css.tag(Li)), [
      Padding([Px(6), Px(0)]),
      BorderBottom([Px(1), Solid, Var(@design.c_border)]),
    ]),
    Global(@css.id("reservation-list").descendant(@css.class_name("fields")), [
      GridTemplateColumns([
        AutoFit([MinMax(Min([Percent(100), Px(180)]), Fr(1))]),
      ]),
    ]),
    Global(@css.id("reservation-list").descendant(@css.tag(Button).enabled()), [
      Color(Var(@design.c_warn)),
      Background([Var(@design.c_page)]),
    ]),
    Global(@css.id("add-reservation").enabled(), [
      Color(Var(@design.c_accent)),
      Background([Var(@design.c_soft)]),
    ]),
    Group(
      [
        @css.class_name("settings").child(@css.class_name("row")),
        @css.class_name("radio-meta"),
      ],
      [FlexWrap(Wrap), Gap([Px(2), Px(12)])],
    ),
    Global(@css.class_name("radio-meta"), [
      @design.caption,
      Color(Var(@design.c_sub)),
    ]),
    Global(
      @css.class_name("settings").descendant(@css.class_name("editor-toggle")),
      [
        Color(Var(@design.c_accent)),
        Gap([Px(4)]),
        FontSize(Px(14)),
        Padding([Px(0), Px(4)]),
      ],
    ),
    Global(
      @css.class_name("editor-toggle").descendant(@css.class_name("icon")),
      [Width(Px(16)), Height(Px(16))],
    ),
    Group(
      [
        @css.class_name("editor-toggle").disabled(),
        @css.class_name("settings")
        .has([@css.attr_eq("aria-expanded", "false")])
        .child(@css.class_name("editor")),
        @css.id("reset-form").not([@css.attr_eq("data-state", "open")]),
        @css.id("restart-form").not([@css.attr_eq("data-state", "open")]),
        @css.id("service-restart-review").not([
          @css.attr_eq("data-state", "open"),
        ]),
      ],
      [Display(None)],
    ),
    Global(@css.class_name("editor"), [
      Display(Grid),
      Gap([Px(12)]),
      Padding([Px(10), Px(0)]),
      MinWidth(Px(0)),
    ]),
    Global(@css.class_name("editor").child(@css.tag(Span)), [
      Color(Var(@design.c_sub)),
      @design.caption,
      OverflowWrap(Anywhere),
    ]),
    Global(@css.class_name("fields"), [
      Display(Grid),
      GridTemplateColumns([Repeat(2, [MinMax(Zero, Fr(1))])]),
      Gap([Px(10)]),
    ]),
    Global(@css.class_name("fields").descendant(@css.tag(Label)), [
      Display(Flex),
      FlexDirection(Column),
      JustifyContent(SpaceBetween),
      Gap([Px(6)]),
      @design.caption,
      Color(Var(@design.c_sub)),
      MinWidth(Px(0)),
    ]),
    Global(
      @css.class_name("editor")
      .has([@css.id("set-dhcp").checked()])
      .descendant(@css.class_name("wan-static")),
      [Display(None)],
    ),
    Global(
      @css.class_name("editor").child(
        @css.tag(Label).has([@css.attr_eq("type", "checkbox")]),
      ),
      [
        Display(Flex),
        @design.field_gap,
        AlignItems(Center),
        @design.control_height,
        Cursor(Pointer),
      ],
    ),
    Global(@css.tag(Input).attr_eq("type", "checkbox"), [
      Margin([Px(0)]),
      Width(Px(18)),
      Height(Px(18)),
      FlexShrink(Number(0)),
    ]),
    Group(
      [
        @css.class_name("fields").descendant(@css.tag(Input)),
        @css.id("reset-text"),
      ],
      [
        MinWidth(Px(0)),
        Width(Percent(100)),
        @design.control_height,
        Background([Var(@design.c_page)]),
        FontSize(Px(16)),
        Color(Var(@design.c_text)),
        Padding([Px(9)]),
        Border([Px(1), Solid, Var(@design.c_control)]),
        @design.control_radius,
      ],
    ),
    Global(@css.class_name("settings").descendant(@css.class_name("actions")), [
      Gap([Px(10)]),
      FlexWrap(Wrap),
    ]),
    Global(@css.class_name("editor").descendant(@css.tag(Button)), [
      Color(Var(@design.c_page)),
      Background([Var(@design.c_accent)]),
      Flex(Number(1)),
      Padding([Px(8), Px(12)]),
      FontSize(Px(14)),
      MinWidth(Min([Percent(100), Px(116)])),
    ]),
    Global(
      @css.class_name("editor").descendant(@css.tag(Button).enabled().hover()),
      [Color(Var(@design.c_page)), Background([Var(@design.c_text)])],
    ),
    Global(@css.class_name("editor").descendant(@css.tag(Button).disabled()), [
      Color(Var(@design.c_muted)),
      Background([Var(@design.c_soft)]),
      Opacity(Number(1)),
    ]),
    Group(
      [
        @css.id("show-reset").enabled(),
        @css.id("cancel-reset"),
        @css.id("show-restart").enabled(),
        @css.id("cancel-restart"),
      ],
      [Background([Var(@design.c_soft)]), Color(Var(@design.c_warn))],
    ),
    Group([@css.id("do-reset").enabled(), @css.id("do-restart").enabled()], [
      Background([Var(@design.c_warn)]),
    ]),
    Global(@css.class_name("maintenance"), [
      Display(Grid),
      Color(Var(@design.c_warn)),
      FontWeight(600),
      @design.caption,
      PaddingBottom(Px(6)),
    ]),
    Global(@css.id("write-progress"), [
      Width(Percent(100)),
      AccentColor(Var(@design.c_secondary)),
    ]),
    Group([@css.id("release"), @css.id("pool"), @css.id("wifi-when")], [
      PaddingBottom(Px(5)),
    ]),
    Global(
      @css.class_name("settings")
      .descendant(@css.class_name("actions"))
      .descendant(@css.tag(Span)),
      [Width(Percent(100)), OverflowWrap(Anywhere), Color(Var(@design.c_sub))],
    ),
    Group(
      [
        @css.class_name("settings")
        .descendant(@css.class_name("actions"))
        .descendant(@css.tag(Span).empty()),
        @css.class_name("maintenance").has([@css.id("maintenance").empty()]),
        @css.id("status")
        .not([@css.attr_eq("data-state", "fresh")])
        .not([@css.attr_eq("data-progress", "true")])
        .descendant(@css.class_name("maintenance")),
        @css.id("status")
        .attr_eq("data-state", "fresh")
        .has([@css.id("maintenance").not([@css.universal().empty()])])
        .adjacent(@css.class_name("dashboard"))
        .descendant(@css.id("update-hint")),
      ],
      [Display(None)],
    ),
    Global(
      @css.class_name("settings")
      .has([@css.class_name("editor-toggle").disabled()])
      .descendant(@css.class_name("actions"))
      .descendant(@css.attr_eq("role", "status")),
      [Color(Var(@design.c_warn)), FontWeight(600)],
    ),
  ]
}
