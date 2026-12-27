///|
fn settings_rules() -> @css.Stylesheet {
  let manual : Array[@css.Selector] = @ui.address_fields().filter_map(field => {
    match field {
      Wan | WanPrefix | Gateway | Resolver =>
        Some(@css.child(@css.attr_eq("id", @ui.Element::Address(field).id())))
      Lan | LanPrefix | First | Last => None
    }
  })
  [
    Include(@design.settings_panel),
    ..@panels.wired_rules(),
    Group(
      [
        @css.selector(@design.settings_panel).child(
          @css.selector(@design.split_row),
        ),
        @css.class_name("radio-meta"),
      ],
      [FlexWrap(Wrap), Gap([Px(2), Px(12)])],
    ),
    Global(@css.class_name("radio-meta"), [
      @design.caption,
      Color(Var(@design.c_sub)),
    ]),
    Global(
      @css.selector(@design.settings_panel).descendant(
        @css.class_name("editor-toggle"),
      ),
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
        @css.selector(@design.settings_panel)
        .has([@css.attr_eq("aria-expanded", "false")])
        .child(@css.selector(@design.editor_panel)),
        @css.id("reset-form").not([@css.attr_eq("data-state", "open")]),
        @css.id("restart-form").not([@css.attr_eq("data-state", "open")]),
        @css.id("service-restart-review").not([
          @css.attr_eq("data-state", "open"),
        ]),
      ],
      [Display(None)],
    ),
    Include(@design.editor_panel),
    Global(@css.selector(@design.editor_panel).child(@css.tag(Span)), [
      Color(Var(@design.c_sub)),
      @design.caption,
      OverflowWrap(Anywhere),
    ]),
    Include(@design.form_grid),
    Global(@css.selector(@design.form_grid).descendant(@css.tag(Label)), [
      Display(Flex),
      FlexDirection(Column),
      JustifyContent(SpaceBetween),
      Gap([Px(6)]),
      @design.caption,
      Color(Var(@design.c_sub)),
      MinWidth(Px(0)),
    ]),
    Global(
      @css.selector(@design.editor_panel)
      .has([@css.id("set-dhcp").checked()])
      .descendant(@css.has(manual)),
      [Display(None)],
    ),
    Global(
      @css.selector(@design.editor_panel).child(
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
        @css.selector(@design.form_grid).descendant(@css.tag(Input)),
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
    Global(
      @css.selector(@design.settings_panel).descendant(
        @css.selector(@design.actions),
      ),
      [Gap([Px(10)]), FlexWrap(Wrap)],
    ),
    Global(@css.selector(@design.editor_panel).descendant(@css.tag(Button)), [
      Color(Var(@design.c_page)),
      Background([Var(@design.c_accent)]),
      Flex(Number(1)),
      Padding([Px(8), Px(12)]),
      FontSize(Px(14)),
      MinWidth(Min([Percent(100), Px(116)])),
    ]),
    Global(
      @css.selector(@design.editor_panel).descendant(
        @css.tag(Button).enabled().hover(),
      ),
      [Color(Var(@design.c_page)), Background([Var(@design.c_text)])],
    ),
    Global(
      @css.selector(@design.editor_panel).descendant(
        @css.tag(Button).disabled(),
      ),
      [
        Color(Var(@design.c_muted)),
        Background([Var(@design.c_soft)]),
        Opacity(Number(1)),
      ],
    ),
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
      @css.selector(@design.settings_panel)
      .descendant(@css.selector(@design.actions))
      .descendant(@css.tag(Span)),
      [Width(Percent(100)), OverflowWrap(Anywhere), Color(Var(@design.c_sub))],
    ),
    Group(
      [
        @css.selector(@design.settings_panel)
        .descendant(@css.selector(@design.actions))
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
      @css.selector(@design.settings_panel)
      .has([@css.class_name("editor-toggle").disabled()])
      .descendant(@css.selector(@design.actions))
      .descendant(@css.attr_eq("role", "status")),
      [Color(Var(@design.c_warn)), FontWeight(600)],
    ),
  ]
}
