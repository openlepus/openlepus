///|
fn network_rules() -> @css.Stylesheet {
  [
    Global(@css.class_name("interface"), [
      Display(Grid),
      Gap([Px(6)]),
      MinWidth(Px(0)),
    ]),
    Global(@css.class_name("network").child(@css.class_name("interface")), [
      GridTemplateRows([Subgrid]),
      GridRow(Span(3)),
    ]),
    Global(
      @css.class_name("interface").adjacent(@css.class_name("interface")),
      [
        BorderInlineStart([Px(1), Solid, Var(@design.c_border)]),
        PaddingInlineStart(Clamp(Px(16), Vw(2), Px(32))),
      ],
    ),
    Global(@css.class_name("interface").child(@css.class_name("row")), [
      FlexWrap(Wrap),
      JustifyContent(SpaceBetween),
      Gap([Px(6)]),
    ]),
    Global(@css.class_name("interface").descendant(@css.tag(H2)), [
      FontSize(Px(15)),
    ]),
    Group(
      [
        @css.class_name("interface").descendant(@css.tag(Strong)),
        @css.id("wifi-name"),
      ],
      [
        FontSize(Px(22)),
        FontWeight(630),
        LetterSpacing(Em(-0.03)),
        OverflowWrap(Anywhere),
      ],
    ),
    Group(
      [
        @css.class_name("interface").descendant(@css.tag(Span)),
        @css.id("wifi-clients"),
        @css.id("pool"),
        @css.id("release"),
        @css.id("lease-empty"),
        @css.id("service-health"),
      ],
      [@design.caption, Color(Var(@design.c_sub)), OverflowWrap(Anywhere)],
    ),
    Global(@css.class_name("interface").descendant(@css.tag(Span)), [
      WhiteSpace(PreLine),
    ]),
    Global(@css.class_name("evidence"), [
      Color(Var(@design.c_muted)),
      @design.caption,
      OverflowWrap(Anywhere),
      FlexWrap(Wrap),
      Gap([Px(2), Px(12)]),
    ]),
    Global(
      @css.class_name("network").child(@css.class_name("gateway-details")),
      [GridColumn(Full), PaddingBottom(Px(6))],
    ),
    Group(
      [
        @css.id("wifi-name").empty(),
        @css.id("wifi-clients").empty(),
        @css.id("wifi-when").empty(),
        @css.id("lease-when").empty(),
      ],
      [Display(None)],
    ),
    Group(
      [
        @css.id("wifi-toggle").attr_eq("data-state", "absent"),
        @css.class_name("wireless")
        .has([@css.id("wifi-toggle").attr_eq("data-state", "absent")])
        .child(@css.class_name("editor")),
      ],
      [Display(None)],
    ),
    Global(
      @css.class_name("interface").has([
        @css.adjacent(@css.class_name("interface")),
      ]),
      [Padding([Px(20), Px(22), Px(20), Px(0)])],
    ),
    Group(
      [
        @css.id("wan-link").attr_eq("data-state", "up"),
        @css.id("wifi-state").attr_eq("data-state", "up"),
      ],
      [Color(Var(@design.c_positive))],
    ),
    Group(
      [
        @css.id("wan-link").attr_eq("data-state", "down"),
        @css.id("wifi-state").attr_eq("data-state", "unready"),
        @css.id("service-health"),
        @css.attr_eq("data-state", "expired"),
      ],
      [Color(Var(@design.c_warn))],
    ),
    Global(@css.id("lease-toggle"), [
      Color(Var(@design.c_accent)),
      FontSize(Px(14)),
    ]),
    Group(
      [
        @css.id("leases")
        .not([@css.has([@css.tag(Li).nth_child(1, @ui.LEASE_PREVIEW + 1)])])
        .adjacent(@css.id("lease-toggle")),
        @css.class_name("leases")
        .has([@css.id("lease-toggle").attr_eq("aria-expanded", "false")])
        .descendant(@css.tag(Li).nth_child(1, @ui.LEASE_PREVIEW + 1)),
      ],
      [Display(None)],
    ),
    Global(@css.class_name("leases"), [Display(Grid), @design.field_gap]),
    Global(@css.id("lease-count"), [
      FontSize(Px(16)),
      FontWeight(640),
      Color(Var(@design.c_sub)),
    ]),
    Global(@css.id("leases"), [Padding([Px(0)]), ListStyle(None)]),
    Global(@css.id("leases").descendant(@css.tag(Li)), [
      Display(Grid),
      GridTemplateColumns([MinMax(Zero, Fr(1)), Auto]),
      Gap([Px(2), Px(12)]),
      Padding([Px(11), Px(0)]),
      OverflowWrap(Anywhere),
      AlignItems(Baseline),
    ]),
    Global(@css.id("leases").descendant(@css.tag(Li)).adjacent(@css.tag(Li)), [
      BorderTop([Px(1), Solid, Var(@design.c_border)]),
    ]),
    Global(
      @css.id("leases")
      .descendant(@css.tag(Li))
      .child(@css.universal().nth_child(2, 0)),
      [TextAlign(End)],
    ),
    Global(
      @css.id("leases")
      .descendant(@css.tag(Li))
      .child(@css.universal().nth_child(1, 3)),
      [Color(Var(@design.c_muted)), @design.caption],
    ),
    Group(
      [
        @css.id("leases").descendant(@css.tag(Li)).descendant(@css.tag(Strong)),
        @css.id("leases")
        .descendant(@css.tag(Li))
        .child(@css.universal().nth_child(0, 2)),
      ],
      [FontWeight(590), FontSize(Px(15))],
    ),
    Global(@css.id("service-health"), [WhiteSpace(PreLine)]),
    Group(
      [
        @css.id("service-health").empty(),
        @css.id("lease-empty").empty(),
        @css.id("leases").empty(),
      ],
      [Display(None)],
    ),
    Global(@css.id("diagnostics"), [
      GridColumn(Full),
      BorderTop([Px(1), Solid, Var(@design.c_border)]),
      FontSize(Px(14)),
      OverflowWrap(Anywhere),
    ]),
    Group(
      [
        @css.id("diagnostics").descendant(@css.tag(Summary)),
        @css.id("open-system"),
      ],
      [@design.control_height, FontSize(Px(15))],
    ),
    Global(@css.id("open-system"), [Color(Var(@design.c_accent))]),
    Global(@css.class_name("network-probe"), [
      BorderTop([Px(1), Solid, Var(@design.c_border)]),
      Padding([Px(12), Px(0)]),
    ]),
    Global(
      @css.class_name("network-probe").descendant(@css.class_name("fields")),
      [GridTemplateColumns([MinMax(Zero, Fr(1))])],
    ),
    Global(
      @css.class_name("network-probe").descendant(@css.class_name("actions")),
      [FlexWrap(Wrap), @design.field_gap],
    ),
    Global(@css.class_name("network-probe").descendant(@css.tag(Button)), [
      @design.control_height,
      Padding([Px(8), Px(12)]),
      Color(Var(@design.c_accent)),
      Background([Var(@design.c_soft)]),
    ]),
    Global(@css.id("probe-output"), [
      Overflow([Auto]),
      MaxHeight(Px(320)),
      Font([Px(12), LineHeight(Number(1.5)), Family([Monospace])]),
    ]),
    Global(@css.id("probe-output").empty(), [Display(None)]),
    Group([@css.class_name("network-tables"), @css.class_name("table-pages")], [
      Display(Grid),
      GridTemplateColumns([Repeat(2, [MinMax(Zero, Fr(1))])]),
      Gap([Px(4), Px(8)]),
    ]),
    Group(
      [
        @css.class_name("network-tables").descendant(@css.tag(Button)),
        @css.class_name("table-pages").descendant(@css.tag(Button)),
      ],
      [@design.control_height, Color(Var(@design.c_accent))],
    ),
    Group(
      [
        @css.id("table-rows").empty(),
        @css.class_name("table-pages").not([
          @css.has([@css.tag(Button).enabled()]),
        ]),
      ],
      [Display(None)],
    ),
    Global(@css.id("table-rows"), [
      MaxHeight(Min([Rem(24), Vh(50)])),
      Overflow([Auto]),
      Font([Px(12), LineHeight(Number(1.5)), Family([Monospace])]),
    ]),
    Global(
      @css.id("table-rows").descendant(
        @css.is_any([@css.tag(Th), @css.tag(Td)]),
      ),
      [
        WhiteSpace(Nowrap),
        TextAlign(Start),
        Padding([Px(6), Px(8)]),
        BorderTop([Px(1), Solid, Var(@design.c_border)]),
      ],
    ),
    Global(@css.id("diagnostic-alert"), [
      @design.caption,
      Color(Var(@design.c_warn)),
    ]),
    Global(@css.id("diagnostics").descendant(@css.tag(P)), [
      Padding([Px(5), Px(0), Px(10)]),
      Color(Var(@design.c_sub)),
    ]),
    Group(
      [
        @css.id("diagnostic-alert").empty(),
        @css.id("diagnostics").descendant(@css.tag(P).empty()),
        @css.id("restart-result").empty(),
      ],
      [Display(None)],
    ),
    Global(@css.id("space-rows"), [WhiteSpace(PreLine)]),
    Group([@css.id("listener-rows").empty(), @css.id("process-rows").empty()], [
      Display(None),
    ]),
    Group(
      [
        @css.id("listener-refresh"),
        @css.id("process-refresh"),
        @css.id("space-refresh"),
      ],
      [@design.control_height, Color(Var(@design.c_accent))],
    ),
    Global(@css.class_name("proc-files"), [
      BorderTop([Px(1), Solid, Var(@design.c_border)]),
      Padding([Px(12), Px(0)]),
    ]),
    Global(@css.class_name("proc-actions"), [
      Display(Flex),
      AlignItems(Center),
      JustifyContent(SpaceBetween),
    ]),
    Global(@css.id("proc-source"), [
      Width(Percent(100)),
      @design.control_height,
      Color(Var(@design.c_text)),
      Background([Var(@design.c_soft)]),
    ]),
    Global(@css.id("proc-read"), [
      @design.control_height,
      Color(Var(@design.c_accent)),
      Padding([Px(0), Px(12)]),
    ]),
    Global(@css.class_name("proc-files").descendant(@css.tag(Label)), [
      Display(Flex),
      AlignItems(Center),
      @design.control_height,
      Gap([Px(6)]),
    ]),
    Global(@css.id("proc-output").empty(), [Display(None)]),
    Group(
      [
        @css.id("listener-rows"),
        @css.id("process-rows"),
        @css.id("proc-output"),
      ],
      [
        MaxHeight(Min([Rem(24), Vh(50)])),
        Overflow([Auto]),
        Font([Px(12), LineHeight(Number(1.5)), Family([Monospace])]),
      ],
    ),
    Global(
      @css.id("diagnostics").descendant(@css.tag(Dl)).child(@css.tag(Div)),
      [
        Display(Grid),
        GridTemplateColumns([MinMax(Zero, Fr(1)), MinMax(Zero, Fr(1))]),
        BorderTop([Px(1), Solid, Var(@design.c_border)]),
        Gap([Px(2), Px(10)]),
        Padding([Px(8), Px(0)]),
      ],
    ),
    Global(@css.id("diagnostics").descendant(@css.tag(Dd)), [TextAlign(End)]),
    Global(@css.id("diagnostics").descendant(@css.tag(Dd).last_child()), [
      GridColumn(Integer(2)),
      @design.caption,
      Color(Var(@design.c_muted)),
    ]),
    Group(
      [
        @css.id("diagnostics").descendant(
          @css.tag(Dd).is_any([
            @css.attr_eq("data-state", "down"),
            @css.attr_eq("data-state", "expired"),
          ]),
        ),
        @css.id("restart-result"),
      ],
      [Color(Var(@design.c_warn))],
    ),
    Global(
      @css.id("restart-result").is_any([
        @css.attr_eq("data-state", "submitting"),
        @css.attr_eq("data-state", "waiting"),
        @css.attr_eq("data-state", "new-boot"),
      ]),
      [Color(Var(@design.c_sub))],
    ),
    Global(@css.id("restart-result").attr_eq("data-state", "observed"), [
      Color(Var(@design.c_positive)),
    ]),
    Global(@css.id("dns"), [
      GridColumn(Full),
      MinWidth(Px(0)),
      FontSize(Px(14)),
      OverflowWrap(Anywhere),
    ]),
    Group(
      [
        @css.id("dns").not([
          @css.has([
            @css.tag(Details).not([@css.attr_eq("data-state", "absent")]),
          ]),
        ]),
        @css.id("dns").descendant(@css.attr_eq("data-state", "absent")),
        @css.id("dns").descendant(@css.tag(Span).empty()),
        @css.id("dns")
        .descendant(@css.attr_eq("data-state", "unknown"))
        .descendant(@css.tag(Dl)),
        @css.id("dns")
        .descendant(@css.attr_eq("data-state", "local"))
        .descendant(@css.class_name("upstream")),
      ],
      [Display(None)],
    ),
    Global(@css.id("dns").descendant(@css.tag(Details)), [
      BorderTop([Px(1), Solid, Var(@design.c_border)]),
    ]),
    Global(@css.id("dns").descendant(@css.tag(Summary)), [
      MinHeight(Px(48)),
      Padding([Px(6), Px(0)]),
    ]),
    Global(@css.id("dns").descendant(@css.tag(Summary)).child(@css.tag(Span)), [
      Display(Flex),
      FlexWrap(Wrap),
      Gap([Px(3), Px(14)]),
      AlignItems(Center),
      MinWidth(Px(0)),
    ]),
    Group(
      [
        @css.id("dns")
        .descendant(@css.tag(Summary))
        .descendant(@css.tag(Span))
        .descendant(@css.tag(Span)),
        @css.id("dns").descendant(@css.tag(Details)).child(@css.tag(Span)),
      ],
      [@design.caption, FontWeight(450), Color(Var(@design.c_sub))],
    ),
    Global(
      @css.id("dns")
      .descendant(@css.tag(Summary))
      .descendant(@css.tag(Span).attr_eq("data-state", "down")),
      [Color(Var(@design.c_warn))],
    ),
    Global(@css.id("dns").descendant(@css.tag(Dl)), [
      Display(Grid),
      GridTemplateColumns([MinMax(Zero, Fr(1)), MinMax(Zero, Auto)]),
      Gap([Px(4), Px(12)]),
      Padding([Px(8), Px(0), Px(16)]),
    ]),
    Global(@css.id("dns").descendant(@css.tag(Dd)), [TextAlign(End)]),
    Global(@css.id("setup"), [
      GridColumn(Full),
      BorderBottom([Px(1), Solid, Var(@design.c_border)]),
      Padding([Px(10), Px(0)]),
      FlexWrap(Wrap),
      Color(Var(@design.c_sub)),
    ]),
    Global(@css.id("setup").descendant(@css.tag(H2)), [
      Color(Var(@design.c_text)),
    ]),
    Global(@css.id("setup-edit"), [
      Color(Var(@design.c_page)),
      Background([Var(@design.c_accent)]),
      Padding([Px(6), Px(12)]),
    ]),
    Global(@css.id("setup-edit").enabled().hover(), [
      Color(Var(@design.c_page)),
      Background([Var(@design.c_text)]),
    ]),
    Global(@css.id("setup-guide"), [
      BorderTop([Px(1), Solid, Var(@design.c_border)]),
      PaddingTop(Px(12)),
      OverflowWrap(Anywhere),
    ]),
    Global(@css.id("setup-reconnect").descendant(@css.tag(A)), [
      Display(Flex),
      AlignItems(Center),
      @design.control_height,
      FontWeight(600),
    ]),
    Global(@css.id("setup-reconnect").descendant(@css.tag(A).attr("href")), [
      Color(Var(@design.c_accent)),
    ]),
    Group(
      [
        @css.id("setup").attr_eq("data-state", "idle"),
        @css.id("setup-guide").attr_eq("data-state", "idle"),
        @css.id("setup-reconnect").attr_eq("data-state", "idle"),
      ],
      [Display(None)],
    ),
    Group(
      [
        @css.id("setup-guide")
        .attr_eq("data-state", "ready")
        .child(@css.class_name("setup-review")),
        @css.id("setup-guide")
        .is_any([
          @css.attr_eq("data-state", "review"),
          @css.has([@css.id("setup-reconnect").attr_eq("data-state", "active")]),
        ])
        .child(@css.class_name("setup-ready")),
      ],
      [Display(None)],
    ),
  ]
}
