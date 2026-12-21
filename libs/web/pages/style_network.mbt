///|
fn traffic_rules() -> Array[Rule] {
  [
    Style(".traffic", [Padding(Spacing([11, 0, 18]))]),
    Style(".download", [Color(Token(Accent))]),
    Style(".upload", [Color(Token(Secondary))]),
    Style("#traffic-pause", [
      Color(Token(Sub)),
      FontSize(Px(13)),
      Padding(Spacing([0, 8])),
      Gap(Px(6)),
    ]),
    Style("#traffic-pause .icon", [Width(Px(15)), Height(Px(15))]),
    Style(
      "#traffic-pause:not([data-state=held])>:nth-child(n+3),#traffic-pause[data-state=held]>:nth-child(-n+2)",
      [Display(None)],
    ),
    Style("#traffic-pause[data-state=held]", [
      Color(Token(Accent)),
      Background(Token(Soft)),
    ]),
    Style(".rates", [
      Display(Grid),
      GridTemplateColumns("repeat(2,minmax(0,1fr))"),
      Margin(Spacing([12, 0, 24])),
    ]),
    Style(".rate-label", [FontWeight(600), Gap(Px(4))]),
    Style(".rate-label::after", [
      Content("\"\""),
      Width(Px(20)),
      MarginInline(Computed("6px 0")),
      BorderTop("2px solid currentColor"),
    ]),
    Style(".upload .rate-label::after", [BorderTopStyle("dashed")]),
    Style(".reading", [AlignItems("baseline"), Gap(Px(7)), FlexWrap("wrap")]),
    Style(".reading strong", [
      Color(Token(Text)),
      FontWeight(630),
      FontSize(Computed("clamp(32px,3.4vw,46px)")),
      LineHeight(1.25),
      LetterSpacing(Computed("-.04em")),
      OverflowWrap("anywhere"),
    ]),
    Style(".reading span", [
      Color(Token(Sub)),
      FontSize(Px(15)),
      FontWeight(500),
    ]),
    Style("#traffic-plot", [
      Height(Computed("clamp(138px,18vh,204px)")),
      Position(Relative),
      Cursor(Crosshair),
      TouchAction("pan-y"),
      Color(Token(Muted)),
      FontSize(Px(12)),
      Background(
        Literal(
          "linear-gradient(to right,var(--grid) 1px,transparent 1px) 0 0 / 12.5% 100%",
        ),
      ),
    ]),
    Style("#traffic-plot svg", [
      Position(Absolute),
      Inset(Px(0)),
      Width(Percent(100)),
      Height(Percent(100)),
      Overflow("visible"),
    ]),
    Style("#traffic-scale,#traffic-empty", [
      Position(Absolute),
      Background(Token(Page)),
      Padding(Spacing([1, 4])),
      PointerEvents("none"),
    ]),
    Style("#traffic-scale", [Top(Px(-10)), Left(Px(0))]),
    Style("#traffic-empty", [
      Inset(Px(0)),
      Width(Computed("fit-content")),
      Height(Computed("fit-content")),
      Margin(Auto),
      FontSize(Px(13)),
    ]),
    Style("#traffic-scale:empty,#traffic-empty:empty,#traffic-cursor", [
      Display(None),
    ]),
    Style(".traffic:has([data-state=held]) #traffic-cursor", [
      Display(Block),
      Position(Absolute),
      InsetBlock(Px(0)),
      BorderLeft("1px dashed var(--text)"),
    ]),
    Style(".traffic-axis", [
      MarginTop(Px(8)),
      FontSize(Px(12)),
      MinHeight(Px(18)),
      Color(Token(Muted)),
    ]),
    Style(".traffic:has([data-state=held]) #traffic-when", [
      Color(Token(Accent)),
      FontWeight(600),
    ]),
  ]
}

///|
fn network_rules() -> Array[Rule] {
  [
    ..activity_rules(),
    Style(".interface", [Display(Grid), Gap(Px(6)), MinWidth(Px(0))]),
    // Both addresses stay on the same baseline when one status wraps.
    Style(".network>.interface", [
      GridTemplateRows("subgrid"),
      GridRow("span 3"),
    ]),
    Style(".interface+.interface", [
      BorderInlineStart(DIVIDER),
      PaddingInlineStart(Computed("clamp(16px,2vw,32px)")),
    ]),
    Style(".interface>.row", [
      FlexWrap("wrap"),
      JustifyContent(SpaceBetween),
      Gap(Px(6)),
    ]),
    Style(".interface h2", [FontSize(Px(15))]),
    Style(".interface strong,#wifi-name", [
      FontSize(Px(22)),
      FontWeight(630),
      LetterSpacing(Computed("-.03em")),
      OverflowWrap("anywhere"),
    ]),
    Style(
      ".interface span,#wifi-clients,#pool,#release,#lease-empty,#service-health",
      [FontSize(Px(13)), Color(Token(Sub)), OverflowWrap("anywhere")],
    ),
    Style(".interface span", [WhiteSpace("pre-line")]),
    Style(".evidence", [
      Color(Token(Muted)),
      FontSize(Px(13)),
      OverflowWrap("anywhere"),
      FlexWrap("wrap"),
      Gap(Spacing([2, 12])),
    ]),
    Style(".network>.gateway-details", [
      GridColumn("1/-1"),
      PaddingBottom(Px(6)),
    ]),
    Style(
      "#wifi-name:empty,#wifi-clients:empty,#wifi-when:empty,#lease-when:empty",
      [Display(None)],
    ),
    Style(
      "#wifi-toggle[data-state=absent],.wireless:has(#wifi-toggle[data-state=absent])>.editor",
      [Display(None)],
    ),
    Style(".interface:has(+.interface)", [Padding(Spacing([20, 22, 20, 0]))]),
    Style("#wan-link[data-state=up],#wifi-state[data-state=up]", [
      Color(Token(Positive)),
    ]),
    Style(
      "#wan-link[data-state=down],#wifi-state[data-state=unready],#service-health,[data-state=expired]",
      [Color(Token(Warn))],
    ),
    Style("#lease-toggle", [Color(Token(Accent)), FontSize(Px(14))]),
    Style(
      "#leases:not(:has(li:nth-child(n+\{@ui.LEASE_PREVIEW+1})))+#lease-toggle,.leases:has(#lease-toggle[aria-expanded=false]) li:nth-child(n+\{@ui.LEASE_PREVIEW+1})",
      [Display(None)],
    ),
    Style(".leases", [Display(Grid), Gap(Px(8))]),
    Style("#lease-count", [FontSize(Px(16)), FontWeight(640), Color(Token(Sub))]),
    Style("#leases", [Padding(Px(0)), ListStyle("none")]),
    Style("#leases li", [
      Display(Grid),
      GridTemplateColumns("minmax(0,1fr) auto"),
      Gap(Spacing([2, 12])),
      Padding(Spacing([11, 0])),
      OverflowWrap("anywhere"),
      AlignItems("baseline"),
    ]),
    Style("#leases li+li", [BorderTop(DIVIDER)]),
    Style("#leases li>:nth-child(even)", [TextAlign("end")]),
    Style("#leases li>:nth-child(n+3)", [Color(Token(Muted)), FontSize(Px(13))]),
    Style("#leases li strong,#leases li>:nth-child(2)", [
      FontWeight(590),
      FontSize(Px(15)),
    ]),
    Style("#service-health", [WhiteSpace("pre-line")]),
    Style("#service-health:empty,#lease-empty:empty,#leases:empty", [
      Display(None),
    ]),
    Style("#diagnostics", [
      GridColumn("1/-1"),
      BorderTop(DIVIDER),
      FontSize(Px(14)),
      OverflowWrap("anywhere"),
    ]),
    Style("#diagnostics summary,#open-system", [
      MinHeight(Px(44)),
      FontSize(Px(15)),
    ]),
    Style("#open-system", [Color(Token(Accent))]),
    Style(".network-probe", [BorderTop(DIVIDER), Padding(Spacing([12, 0]))]),
    Style(".network-probe .fields", [GridTemplateColumns("minmax(0,1fr)")]),
    Style(".network-probe .actions", [FlexWrap("wrap"), Gap(Px(8))]),
    Style(".network-probe button", [
      MinHeight(Px(44)),
      Padding(Spacing([8, 12])),
      Color(Token(Accent)),
      Background(Token(Soft)),
    ]),
    Style("#probe-output", [
      Overflow("auto"),
      MaxHeight(Px(320)),
      Font("12px/1.5 monospace"),
    ]),
    Style("#probe-output:empty", [Display(None)]),
    Style(".network-tables,.table-pages", [
      Display(Grid),
      GridTemplateColumns("repeat(2,minmax(0,1fr))"),
      Gap(Spacing([4, 8])),
    ]),
    Style(".network-tables button,.table-pages button", [
      MinHeight(Px(44)),
      Color(Token(Accent)),
    ]),
    Style("#table-rows:empty,.table-pages:not(:has(button:enabled))", [
      Display(None),
    ]),
    Style("#table-rows", [
      MaxHeight(Computed("min(24rem,50vh)")),
      Overflow("auto"),
      Font("12px/1.5 monospace"),
    ]),
    Style("#table-rows :is(th,td)", [
      WhiteSpace("nowrap"),
      TextAlign("start"),
      Padding(Spacing([6, 8])),
      BorderTop(DIVIDER),
    ]),
    Style("#diagnostic-alert", [FontSize(Px(13)), Color(Token(Warn))]),
    Style("#diagnostics p", [Padding(Spacing([5, 0, 10])), Color(Token(Sub))]),
    Style(
      "#diagnostic-alert:empty,#diagnostics p:empty,#restart-result:empty",
      [Display(None)],
    ),
    Style("#space-rows", [WhiteSpace("pre-line")]),
    Style("#listener-rows:empty,#process-rows:empty", [Display(None)]),
    Style("#listener-refresh,#process-refresh,#space-refresh", [
      MinHeight(Px(44)),
      Color(Token(Accent)),
    ]),
    Style(".proc-files", [BorderTop(DIVIDER), Padding(Spacing([12, 0]))]),
    Style(".proc-actions", [
      Display(Flex),
      AlignItems("center"),
      JustifyContent(SpaceBetween),
    ]),
    Style("#proc-source", [
      Width(Percent(100)),
      MinHeight(Px(44)),
      Color(Token(Text)),
      Background(Token(Soft)),
    ]),
    Style("#proc-read", [
      MinHeight(Px(44)),
      Color(Token(Accent)),
      Padding(Spacing([0, 12])),
    ]),
    Style(".proc-files label", [
      Display(Flex),
      AlignItems("center"),
      MinHeight(Px(44)),
      Gap(Spacing([6])),
    ]),
    Style("#proc-output:empty", [Display(None)]),
    Style("#listener-rows,#process-rows,#proc-output", [
      MaxHeight(Computed("min(24rem,50vh)")),
      Overflow("auto"),
      Font("12px/1.5 monospace"),
    ]),
    Style("#diagnostics dl>div", [
      Display(Grid),
      GridTemplateColumns("minmax(0,1fr) minmax(0,1fr)"),
      BorderTop(DIVIDER),
      Gap(Spacing([2, 10])),
      Padding(Spacing([8, 0])),
    ]),
    Style("#diagnostics dd", [TextAlign("end")]),
    Style("#diagnostics dd:last-child", [
      GridColumn("2"),
      FontSize(Px(13)),
      Color(Token(Muted)),
    ]),
    Style(
      "#diagnostics dd:is([data-state=down],[data-state=expired]),#restart-result",
      [Color(Token(Warn))],
    ),
    Style(
      "#restart-result:is([data-state=submitting],[data-state=waiting],[data-state=new-boot])",
      [Color(Token(Sub))],
    ),
    Style("#restart-result[data-state=observed]", [Color(Token(Positive))]),
    Style("#dns", [
      GridColumn("1/-1"),
      MinWidth(Px(0)),
      FontSize(Px(14)),
      OverflowWrap("anywhere"),
    ]),
    Style(
      "#dns:not(:has(details:not([data-state=absent]))),#dns [data-state=absent],#dns span:empty,#dns [data-state=unknown] dl,#dns [data-state=local] .upstream",
      [Display(None)],
    ),
    Style("#dns details", [BorderTop(DIVIDER)]),
    Style("#dns summary", [MinHeight(Px(48)), Padding(Spacing([6, 0]))]),
    Style("#dns summary>span", [
      Display(Flex),
      FlexWrap("wrap"),
      Gap(Spacing([3, 14])),
      AlignItems("center"),
      MinWidth(Px(0)),
    ]),
    Style("#dns summary span span,#dns details>span", [
      FontSize(Px(13)),
      FontWeight(450),
      Color(Token(Sub)),
    ]),
    Style("#dns summary span[data-state=down]", [Color(Token(Warn))]),
    Style("#dns dl", [
      Display(Grid),
      GridTemplateColumns("minmax(0,1fr) minmax(0,auto)"),
      Gap(Spacing([4, 12])),
      Padding(Spacing([8, 0, 16])),
    ]),
    Style("#dns dd", [TextAlign("end")]),
  ]
}

///|
fn form_rules() -> Array[Rule] {
  [
    Style("#setup", [
      GridColumn("1/-1"),
      BorderBottom(DIVIDER),
      Padding(Spacing([10, 0])),
      FlexWrap("wrap"),
      Color(Token(Sub)),
    ]),
    Style("#setup h2", [Color(Token(Text))]),
    Style("#setup-edit", [
      Color(Token(Page)),
      Background(Token(Accent)),
      Padding(Spacing([6, 12])),
    ]),
    Style("#setup-edit:enabled:hover", [
      Color(Token(Page)),
      Background(Token(Text)),
    ]),
    Style("#setup-guide", [
      BorderTop(DIVIDER),
      PaddingTop(Px(12)),
      OverflowWrap("anywhere"),
    ]),
    Style("#setup-reconnect a", [
      Display(Flex),
      AlignItems("center"),
      MinHeight(Px(TOUCH)),
      FontWeight(600),
    ]),
    Style("#setup-reconnect a[href]", [Color(Token(Accent))]),
    Style(
      "#setup[data-state=idle],#setup-guide[data-state=idle],#setup-reconnect[data-state=idle]",
      [Display(None)],
    ),
    Style(
      "#setup-guide[data-state=ready]>.setup-review,#setup-guide:is([data-state=review],:has(#setup-reconnect[data-state=active]))>.setup-ready",
      [Display(None)],
    ),
    Style(".settings", [Display(Grid), Gap(Px(4)), Padding(Spacing([10, 0]))]),
    Style("#dhcp-status,#reservations", [
      Display(Grid),
      Gap(Px(5)),
      MinWidth(Px(0)),
      OverflowWrap("anywhere"),
    ]),
    Style("#dhcp-status,#reservations>span", [
      FontSize(Px(13)),
      Color(Token(Sub)),
    ]),
    Style(
      "#dhcp-status[data-state=absent],#dhcp-status span:empty,#reservations[data-state=absent]",
      [Display(None)],
    ),
    Style("#lease-storage:not([data-state=ready]),#pool-conflict,#pool-empty", [
      Color(Token(Warn)),
    ]),
    Style("#reservations", [BorderTop(DIVIDER), PaddingTop(Px(12)), Gap(Px(8))]),
    Style("#reservation-list", [ListStyle("none"), Padding(Px(0))]),
    Style("#reservation-list:empty", [Display(None)]),
    Style("#reservations[data-state=saved] #add-reservation", [Display(None)]),
    Style("#reservation-list li", [
      Padding(Spacing([6, 0])),
      BorderBottom(DIVIDER),
    ]),
    Style("#reservation-list .fields", [
      GridTemplateColumns("repeat(auto-fit,minmax(min(100%,180px),1fr))"),
    ]),
    Style("#reservation-list button:enabled", [
      Color(Token(Warn)),
      Background(Token(Page)),
    ]),
    Style("#add-reservation:enabled", [
      Color(Token(Accent)),
      Background(Token(Soft)),
    ]),
    Style(".settings>.row,.radio-meta", [
      FlexWrap("wrap"),
      Gap(Spacing([2, 12])),
    ]),
    Style(".radio-meta", [FontSize(Px(13)), Color(Token(Sub))]),
    Style(".settings .editor-toggle", [
      Color(Token(Accent)),
      Gap(Px(4)),
      FontSize(Px(14)),
      Padding(Spacing([0, 4])),
    ]),
    Style(".editor-toggle .icon", [Width(Px(16)), Height(Px(16))]),
    Style(
      ".editor-toggle:disabled,.settings:has([aria-expanded=false])>.editor,#reset-form:not([data-state=open]),#restart-form:not([data-state=open]),#service-restart-review:not([data-state=open])",
      [Display(None)],
    ),
    Style(".editor", [
      Display(Grid),
      Gap(Px(12)),
      Padding(Spacing([10, 0])),
      MinWidth(Px(0)),
    ]),
    Style(".editor>span", [
      Color(Token(Sub)),
      FontSize(Px(13)),
      OverflowWrap("anywhere"),
    ]),
    Style(".fields", [
      Display(Grid),
      GridTemplateColumns("repeat(2,minmax(0,1fr))"),
      Gap(Px(10)),
    ]),
    Style(".fields label", [
      Display(Flex),
      FlexDirection("column"),
      JustifyContent(SpaceBetween),
      Gap(Px(6)),
      FontSize(Px(13)),
      Color(Token(Sub)),
      MinWidth(Px(0)),
    ]),
    Style(".editor:has(#set-dhcp:checked) .wan-static", [Display(None)]),
    Style(".editor>label:has([type=checkbox])", [
      Display(Flex),
      Gap(Px(8)),
      AlignItems("center"),
      MinHeight(Px(TOUCH)),
      Cursor(Pointer),
    ]),
    Style("input[type=checkbox]", [
      Margin(Px(0)),
      Width(Px(18)),
      Height(Px(18)),
      FlexShrink(0),
    ]),
    Style(".fields input,#reset-text", [
      MinWidth(Px(0)),
      Width(Percent(100)),
      MinHeight(Px(TOUCH)),
      Background(Token(Page)),
      FontSize(Px(16)),
      Color(Token(Text)),
      Padding(Px(9)),
      Border("1px solid var(--control)"),
      BorderRadius(Px(6)),
    ]),
    Style(".settings .actions", [Gap(Px(10)), FlexWrap("wrap")]),
    Style(".editor button", [
      Color(Token(Page)),
      Background(Token(Accent)),
      Flex(1),
      Padding(Spacing([8, 12])),
      FontSize(Px(14)),
      MinWidth(Computed("min(100%,116px)")),
    ]),
    Style(".editor button:enabled:hover", [
      Color(Token(Page)),
      Background(Token(Text)),
    ]),
    Style(".editor button:disabled", [
      Color(Token(Muted)),
      Background(Token(Soft)),
      Opacity(1),
    ]),
    Style(
      "#show-reset:enabled,#cancel-reset,#show-restart:enabled,#cancel-restart",
      [Background(Token(Soft)), Color(Token(Warn))],
    ),
    Style("#do-reset:enabled,#do-restart:enabled", [Background(Token(Warn))]),
    Style(".maintenance", [
      Display(Grid),
      Color(Token(Warn)),
      FontWeight(600),
      FontSize(Px(13)),
      PaddingBottom(Px(6)),
    ]),
    Style("#write-progress", [
      Width(Percent(100)),
      AccentColor(Token(Secondary)),
    ]),
    Style("#release,#pool,#wifi-when", [PaddingBottom(Px(5))]),
    Style(".settings .actions span", [
      Width(Percent(100)),
      OverflowWrap("anywhere"),
      Color(Token(Sub)),
    ]),
    Style(
      ".settings .actions span:empty,.maintenance:has(#maintenance:empty),#status:not([data-state=fresh]):not([data-progress=true]) .maintenance,#status[data-state=fresh]:has(#maintenance:not(:empty))+.dashboard #update-hint",
      [Display(None)],
    ),
    Style(".settings:has(.editor-toggle:disabled) .actions [role=status]", [
      Color(Token(Warn)),
      FontWeight(600),
    ]),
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
      MinHeight(Px(TOUCH)),
      Border("1px solid var(--control)"),
      BorderRadius(Px(6)),
      MinWidth(Px(0)),
    ]),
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
