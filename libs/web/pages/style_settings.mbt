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
    ..@design.editor_rules(extra_inputs=[@css.id("reset-text")]),
    Group(
      [
        @css.id("reset-form").not([@css.attr_eq("data-state", "open")]),
        @css.id("restart-form").not([@css.attr_eq("data-state", "open")]),
        @css.id("service-restart-review").not([
          @css.attr_eq("data-state", "open"),
        ]),
      ],
      [Display(None)],
    ),
    Global(
      @css.selector(@design.editor_panel)
      .has([@css.id("set-dhcp").checked()])
      .descendant(@css.has(manual)),
      [Display(None)],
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
    Group(
      [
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
  ]
}
