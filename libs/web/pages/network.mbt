///|
fn interface_card(
  lang : @ui.Locale,
  port : @ui.Port,
  inline_probe~ : Bool,
) -> Html {
  let (title, initial) : (@ui.Message, @ui.Message) = match port {
    Wan => (Wan, Checking)
    Lan => (Lan, Local)
  }
  div(
    "card ports interface",
    [
      div("row", [
        network_heading(
          lang.text(title),
          if port == Wan {
            "globe"
          } else {
            "ethernet-port"
          },
        ),
        el(Span, attrs=[Id(Link(port))], [Text(lang.text(initial))]),
      ]),
      ..@panels.port(port).map(field => {
        match field.id {
          Ip(_) => el(Strong, attrs=[Id(field.id), Dir("ltr")], [Text("—")])
          _ => el(Span, attrs=[Id(field.id)], [Text("—")])
        }
      }),
      ..if port == Wan && inline_probe {
        [gateway_details(lang)]
      } else {
        []
      },
    ],
  )
}

///|
fn gateway_details(lang : @ui.Locale) -> Html {
  div("row gateway-details evidence", [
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
  ])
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
        div("fields", [
          el(Label, [
            Text(lang.text(ProbeTarget)),
            Void(Input, [Type("text"), Id(ProbeTarget), Dir("ltr")]),
          ]),
          el(Label, [
            Text(lang.text(ProbeResolver)),
            Void(Input, [Type("text"), Id(ProbeResolver), Dir("ltr")]),
          ]),
        ]),
        div("actions", [
          el(Button, attrs=[Type("button"), Id(ProbeEcho)], [
            Text(lang.text(ProbeEcho)),
          ]),
          el(Button, attrs=[Type("button"), Id(ProbeA)], [
            Text(lang.text(ProbeA)),
          ]),
          el(Button, attrs=[Type("button"), Id(ProbeAAAA)], [
            Text(lang.text(ProbeAAAA)),
          ]),
        ]),
        el(P, attrs=[Id(ProbeStatus), AriaLive("polite")], []),
        el(Pre, attrs=[Id(ProbeOutput), Dir("ltr"), Tabindex(0)], []),
      ]),
      el(Button, attrs=[Type("button"), Id(ListenerRefresh)], [
        Text(lang.text(ListenerRefresh)),
      ]),
      el(P, attrs=[Id(ListenerStatus), AriaLive("polite")], []),
      el(Pre, attrs=[Id(ListenerRows), Tabindex(0)], []),
      el(Button, attrs=[Type("button"), Id(ProcessRefresh)], [
        Text(lang.text(ProcessRefresh)),
      ]),
      el(P, attrs=[Id(ProcessStatus), AriaLive("polite")], []),
      el(Pre, attrs=[Id(ProcessRows), Tabindex(0)], []),
      el(Button, attrs=[Type("button"), Id(SpaceRefresh)], [
        Text(lang.text(SpaceRefresh)),
      ]),
      el(P, attrs=[Id(SpaceRows), AriaLive("polite")], []),
      div(
        "network-tables",
        @model.NetworkTable::all().map(table => {
          el(Button, attrs=[Type("button"), Id(TableButton(table))], [
            Text(lang.text(TableButton(table))),
          ])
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
        el(Button, attrs=[Type("button"), Id(TablePrevious), Disabled], [
          Text(lang.text(TablePrevious)),
        ]),
        el(Button, attrs=[Type("button"), Id(TableNext), Disabled], [
          Text(lang.text(TableNext)),
        ]),
      ]),
      div("service-restart", [
        el(
          Button,
          attrs=[Id(ServiceRestartRefresh), Type("button"), Disabled],
          [Text(lang.text(ServiceRestartRefresh))],
        ),
        div("actions", [
          el(Button, attrs=[Id(ServiceRestartDns), Type("button"), Disabled], [
            Text(lang.text(ServiceRestartDns)),
          ]),
          el(Button, attrs=[Id(ServiceRestartDhcp), Type("button"), Disabled], [
            Text(lang.text(ServiceRestartDhcp)),
          ]),
        ]),
        div("actions", [
          el(
            Button,
            attrs=[Id(ServiceRestartHttps), Type("button"), Disabled],
            [Text(lang.text(ServiceRestartHttps))],
          ),
          el(Button, attrs=[Id(ServiceRestartNtp), Type("button"), Disabled], [
            Text(lang.text(ServiceRestartNtp)),
          ]),
        ]),
        el(
          Button,
          attrs=[Id(ServiceRestartManager), Type("button"), Disabled],
          [Text(lang.text(ServiceRestartManager))],
        ),
        el(
          Button,
          attrs=[Id(ServiceRestartNetwork), Type("button"), Disabled],
          [Text(lang.text(ServiceRestartNetwork))],
        ),
        el(Div, attrs=[Id(ServiceRestartReview), Class("editor")], [
          el(P, attrs=[Id(ServiceRestartLabel)], []),
          div("actions", [
            el(
              Button,
              attrs=[Id(ServiceRestartConfirm), Type("button"), Disabled],
              [Text(lang.text(ConfirmRestart))],
            ),
            el(Button, attrs=[Id(ServiceRestartCancel), Type("button")], [
              Text(lang.text(Cancel)),
            ]),
          ]),
        ]),
        el(P, attrs=[Id(ServiceRestartFeedback), Role("status")], []),
      ]),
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
        div("proc-actions", [
          el(Button, attrs=[Type("button"), Id(ProcRead)], [
            Text(lang.text(ProcRead)),
          ]),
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
        [Attr::Class("upstream")]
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
      div("row evidence", [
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
  fields : Array[Html],
) -> Html {
  el(
    Div,
    attrs=[Id(Panel(form.editor)), Class("editor")],
    [
      ..fields,
      div("actions", [
        el(Button, attrs=[Id(form.apply), Type("button"), Disabled], [
          Text(lang.text(form.apply_label)),
        ]),
        el(Button, attrs=[Id(form.confirm), Type("button"), Disabled], [
          Text(lang.text(Confirm)),
        ]),
        el(Span, attrs=[Role("status"), Id(form.result)], []),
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
  let attrs : Array[Attr] = match editor {
    Some(editor) => [Id(EditorTitle(editor))]
    None => []
  }
  el(H2, attrs~, [icon(symbol), Text(title)])
}
