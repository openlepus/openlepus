///|
fn interface_card(
  lang : @ui.Locale,
  port : @ui.Port,
  inline_probe~ : Bool,
) -> Html {
  @panels.port_card(
    lang,
    port,
    heading=(title, symbol) => @view.from_node(network_heading(title, symbol)),
    details=if port == Wan && inline_probe {
      [@view.from_node(gateway_details(lang))]
    } else {
      []
    },
  ).to_node()
}

///|
fn gateway_details(lang : @ui.Locale) -> Html {
  el(
    Div,
    attrs=[
      Inline(@design.split_row),
      Class("gateway-details"),
      Inline(evidence_style),
    ],
    [
      el(Span, attrs=[Id(WanSource)], [Text("—")]),
      el(Span, [
        Text(lang.text(GatewayPing) + " "),
        el(Span, attrs=[Id(GatewayTarget), Dir("ltr")], [Text("—")]),
        Text(" · "),
        el(Span, attrs=[Id(GatewayWhen)], [Text(lang.text(Reading))]),
      ]),
      el(Span, [
        Text(lang.text(Resolver) + " "),
        el(Span, attrs=[Id(WanResolver), Dir("ltr")], [Text("—")]),
      ]),
      el(Span, attrs=[Id(Internet)], [Text(lang.text(InternetUnverified))]),
    ],
  )
}

///|
fn diagnostics_card(lang : @ui.Locale, tf~ : Bool, system~ : Bool) -> Html {
  let rows = @ui.diagnostics().map(check => {
    el(Div, [
      el(Dt, [Text(lang.text(check.label()))]),
      el(Dd, attrs=[Id(DiagnosticResult(check))], [
        Text(lang.text(CheckResult(Unknown))),
      ]),
      el(Dd, attrs=[Id(DiagnosticAge(check))], [Text(lang.text(AgeUnknown))]),
    ])
  })
  el(
    Details,
    attrs=[Id(Diagnostics)],
    [
      el(Summary, [
        Text(lang.text(Diagnostics)),
        el(Span, attrs=[Id(DiagnosticAlert)], []),
        icon("chevron-down"),
      ]),
      el(P, attrs=[Id(DiagnosticAdvice)], []),
      el(Dl, rows),
      div("network-probe", [
        el(H3, [Text(lang.text(ProbeTitle))]),
        node(
          @view.form_grid([
            @view.text_input(ProbeTarget, lang.text(ProbeTarget), ltr=true),
            @view.text_input(ProbeResolver, lang.text(ProbeResolver), ltr=true),
          ]),
        ),
        node(
          @view.actions([
            @view.button(ProbeEcho, lang.text(ProbeEcho)),
            @view.button(ProbeA, lang.text(ProbeA)),
            @view.button(ProbeAAAA, lang.text(ProbeAAAA)),
          ]),
        ),
        el(P, attrs=[Id(ProbeStatus), AriaLive("polite")], []),
        el(Pre, attrs=[Id(ProbeOutput), Dir("ltr"), Tabindex(0)], []),
      ]),
      node(@view.button(ListenerRefresh, lang.text(ListenerRefresh))),
      el(P, attrs=[Id(ListenerStatus), AriaLive("polite")], []),
      el(Pre, attrs=[Id(ListenerRows), Tabindex(0)], []),
      node(@view.button(ProcessRefresh, lang.text(ProcessRefresh))),
      el(P, attrs=[Id(ProcessStatus), AriaLive("polite")], []),
      el(Pre, attrs=[Id(ProcessRows), Tabindex(0)], []),
      node(@view.button(SpaceRefresh, lang.text(SpaceRefresh))),
      el(P, attrs=[Id(SpaceRows), AriaLive("polite")], []),
      div(
        "network-tables",
        @model.NetworkTable::all().map(table => {
          node(@view.button(TableButton(table), lang.text(TableButton(table))))
        }),
      ),
      el(P, attrs=[Id(TableStatus), AriaLive("polite")], []),
      el(
        Div,
        attrs=[
          Id(TableRows),
          Dir("ltr"),
          Tabindex(0),
          AriaLabelledby([TableStatus]),
        ],
        [],
      ),
      el(Template, [
        el(Table, [
          el(Thead, [el(Tr, [el(Th, [])])]),
          el(Tbody, [el(Tr, [el(Td, [])])]),
        ]),
      ]),
      div("table-pages", [
        node(
          @view.button(TablePrevious, lang.text(TablePrevious), disabled=true),
        ),
        node(@view.button(TableNext, lang.text(TableNext), disabled=true)),
      ]),
      restart_panel(lang).to_node(),
      el(Div, attrs=[Class("proc-files")], [
        el(Strong, [Text(lang.text(ProcTitle))]),
        el(
          Select,
          attrs=[Id(ProcSource), AriaLabel(lang.text(ProcTitle))],
          [
            ..@model.ProcSource::all().map(source => {
              el(Option, attrs=[Value(source.key())], [
                Text(lang.text(ProcLabel(source)) + " · " + source.path()),
              ])
            }),
            el(Option, attrs=[Value(@model.KERNEL_KEY)], [
              Text(lang.text(KernelTitle)),
            ]),
          ],
        ),
        el(Div, attrs=[Inline(proc_actions)], [
          node(@view.button(ProcRead, lang.text(ProcRead))),
          el(Label, [
            Void(Input, [Type("checkbox"), Id(ProcTail), Disabled]),
            Text(lang.text(ProcTail)),
          ]),
        ]),
        el(P, attrs=[Id(ProcStatus), AriaLive("polite")], []),
        el(Pre, attrs=[Id(ProcOutput), Tabindex(0)], []),
      ]),
      activity_history(lang),
      ..if system {
        [
          el(
            Button,
            attrs=[Type("button"), Id(OpenSystem), AriaControls(Panel(System))],
            [Text(lang.text(if tf { TfActions } else { SystemActions }))],
          ),
          ..if tf {
            []
          } else {
            [el(P, [Text(lang.text(RescueGuide))])]
          },
        ]
      } else {
        []
      },
    ],
  )
}

///|
fn dns_card(lang : @ui.Locale) -> Html {
  let panels = []
  for kind in [@model.NetworkKind::Wired, Wireless] {
    let rows = []
    for metric in @ui.dns_metrics() {
      let attrs = if metric.uses_upstream() {
        [Attribute::Class("upstream")]
      } else {
        []
      }
      rows.push(el(Dt, attrs~, [Text(lang.text(DnsCount(metric)))]))
      rows.push(el(Dd, attrs=[Id(DnsCount(kind, metric)), ..attrs], []))
    }
    panels.push(
      el(Details, attrs=[Id(DnsPanel(kind)), DataState("absent")], [
        el(Summary, [
          el(Span, [
            el(Strong, [Text(lang.text(DnsTitle(kind)))]),
            el(Span, attrs=[Id(DnsLocal(kind))], []),
            el(Span, attrs=[Id(DnsUpstream(kind))], []),
          ]),
          icon("chevron-down"),
        ]),
        el(Span, attrs=[Id(DnsPeriod(kind))], []),
        el(Dl, rows),
      ]),
    )
  }
  el(Div, attrs=[Id(Dns)], panels)
}

///|
fn clients_card(lang : @ui.Locale) -> Html {
  card(
    "leases",
    lang.text(Leases),
    "monitor",
    tools=[el(Span, attrs=[Id(LeaseCount)], [])],
    [
      el(Span, attrs=[Id(ServiceHealth), Role("status")], []),
      el(Div, attrs=[Inline(@design.split_row), Inline(evidence_style)], [
        el(Span, [Text(lang.text(LeaseInfo))]),
        el(Span, attrs=[Id(LeaseWhen)], []),
      ]),
      el(Span, attrs=[Id(LeaseEmpty)], [Text(lang.text(Reading))]),
      el(Ul, attrs=[Id(Leases)], []),
      el(
        Button,
        attrs=[
          Id(LeaseToggle),
          Type("button"),
          AriaControls(Leases),
          AriaExpanded(false),
        ],
        [Text(lang.text(ShowAll))],
      ),
      el(Template, attrs=[Id(LeaseRow)], [
        el(Li, [
          el(Strong, attrs=[Dir("auto")], []),
          el(Span, attrs=[Dir("ltr")], []),
          el(Span, attrs=[Dir("ltr")], []),
          el(Span, []),
        ]),
      ]),
    ],
  )
}

///|
fn trial_panel(
  lang : @ui.Locale,
  form : @ui.TrialEditor,
  fields : Array[View],
) -> View {
  @view.editor_panel(
    Panel(form.editor),
    [
      ..fields,
      @view.actions([
        @view.button(form.apply, lang.text(form.apply_label), disabled=true),
        @view.button(form.confirm, lang.text(Confirm), disabled=true),
        @view.feedback(form.result, inline=true),
      ]),
      operation_steps(form.editor),
    ],
  )
}

///|
fn editor_toggle(
  lang : @ui.Locale,
  editor : @ui.Editor,
  label : String,
) -> Html {
  el(
    Button,
    attrs=[
      Type("button"),
      Class("editor-toggle"),
      Id(Toggle(editor)),
      AriaLabelledby([ToggleLabel(editor), EditorTitle(editor)]),
      Title(label),
      AriaExpanded(false),
      AriaControls(Panel(editor)),
    ],
    [
      el(Span, attrs=[Id(ToggleLabel(editor))], [Text(lang.text(Settings))]),
      icon("chevron-down"),
    ],
  )
}

///|
fn network_heading(
  title : String,
  symbol : String,
  editor? : @ui.Editor,
) -> Html {
  let attrs : Array[Attribute] = match editor {
    Some(editor) => [Id(EditorTitle(editor))]
    None => []
  }
  el(H2, attrs~, [icon(symbol), Text(title)])
}

///|
fn restart_panel(lang : @ui.Locale) -> View {
  fn pending(id : @ui.Element, label : @ui.Message) -> View {
    @view.button(id, lang.text(label), disabled=true)
  }
  @view.group([
    pending(ServiceRestartRefresh, ServiceRestartRefresh),
    @view.actions([
      pending(ServiceRestartDns, ServiceRestartDns),
      pending(ServiceRestartDhcp, ServiceRestartDhcp),
    ]),
    @view.actions([
      pending(ServiceRestartHttps, ServiceRestartHttps),
      pending(ServiceRestartNtp, ServiceRestartNtp),
    ]),
    pending(ServiceRestartManager, ServiceRestartManager),
    pending(ServiceRestartNetwork, ServiceRestartNetwork),
    @view.confirmation(
      ServiceRestartReview,
      Live(ServiceRestartLabel),
      confirm=(ServiceRestartConfirm, lang.text(ConfirmRestart)),
      cancel=(ServiceRestartCancel, lang.text(Cancel)),
    ),
    @view.feedback(ServiceRestartFeedback),
  ])
}

///|
fn settings_heading(
  lang : @ui.Locale,
  editor : @ui.Editor,
  title : String,
  symbol : String,
  toggle~ : String,
) -> View {
  @view.split_row([
    @view.from_node(network_heading(title, symbol, editor~)),
    @view.from_node(editor_toggle(lang, editor, toggle)),
  ])
}
