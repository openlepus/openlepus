///|
fn interface_card(
  lang : @ui.Locale,
  port : @ui.Port,
  inline_probe~ : Bool,
  extra~ : Array[View] = [],
  wlan~ : Bool = false,
) -> View {
  @panels.port_card(
    lang,
    port,
    heading=(title, symbol) => {
      network_heading(title, if wlan { "wifi" } else { symbol })
    },
    details=if port == Wan && inline_probe {
      [gateway_details(lang), ..extra]
    } else {
      extra
    },
  )
}

///|
fn gateway_details(lang : @ui.Locale) -> View {
  let t = key => lang.text(key)
  el(
    Div,
    attrs=[
      Class("ui-split-row ui-evidence"),
      Inline(@design.split_row),
      Inline(evidence_style),
    ],
    [
      reading(WanSource, placeholder="—"),
      inline_text([
        Text(t(GatewayPing) + " "),
        reading(GatewayTarget, placeholder="—", ltr=true),
        Text(" · "),
        reading(GatewayWhen, placeholder=t(Reading)),
      ]),
      inline_text([
        Text(t(Resolver) + " "),
        reading(WanResolver, placeholder="—", ltr=true),
      ]),
      reading(Internet, placeholder=t(InternetUnverified)),
    ],
  )
}

///|
fn diagnostics_card(lang : @ui.Locale, tf~ : Bool, system~ : Bool) -> View {
  let t = key => lang.text(key)
  let rows = @ui.diagnostics().map(check => {
    el(Div, [
      el(Dt, [Text(t(check.label()))]),
      el(Dd, attrs=[Id(DiagnosticResult(check))], [
        Text(t(CheckResult(Unknown))),
      ]),
      el(Dd, attrs=[Id(DiagnosticAge(check))], [Text(t(AgeUnknown))]),
    ])
  })
  el(
    Details,
    attrs=[Id(Diagnostics)],
    [
      el(Summary, [
        Text(t(Diagnostics)),
        el(Span, attrs=[Id(DiagnosticAlert)], []),
        icon("chevron-down"),
      ]),
      el(P, attrs=[Id(DiagnosticAdvice)], []),
      el(Dl, rows),
      div("network-probe", [
        el(H3, [Text(t(ProbeTitle))]),
        form_grid([
          text_input(ProbeTarget, t(ProbeTarget), ltr=true),
          text_input(ProbeResolver, t(ProbeResolver), ltr=true),
        ]),
        actions(@ui.probe_actions.map(action => @panels.probe(action).view(t))),
        el(P, attrs=[Id(ProbeStatus), AriaLive("polite")], []),
        el(Pre, attrs=[Id(ProbeOutput), Dir("ltr"), Tabindex(0)], []),
      ]),
      button({ id: ListenerRefresh, label: t(ListenerRefresh), }),
      el(P, attrs=[Id(ListenerStatus), AriaLive("polite")], []),
      el(Pre, attrs=[Id(ListenerRows), Tabindex(0)], []),
      button({ id: ProcessRefresh, label: t(ProcessRefresh), }),
      el(P, attrs=[Id(ProcessStatus), AriaLive("polite")], []),
      el(Pre, attrs=[Id(ProcessRows), Tabindex(0)], []),
      button({ id: SpaceRefresh, label: t(SpaceRefresh), }),
      el(P, attrs=[Id(SpaceRows), AriaLive("polite")], []),
      action_grid(
        @model.NetworkTable::all().map(table => {
          button({
            id: @ui.Element::TableButton(table),
            label: t(TableButton(table)),
          })
        }),
      ),
      data_table(TableRows, status=TableStatus, ltr=true),
      pagination(
        previous=(TablePrevious, t(TablePrevious)),
        next=(TableNext, t(TableNext)),
      ),
      restart_panel(lang),
      el(Div, attrs=[Class("proc-files")], [
        el(Strong, [Text(t(ProcTitle))]),
        el(
          Select,
          attrs=[Id(ProcSource), AriaLabel(t(ProcTitle))],
          [
            ..@model.ProcSource::all().map(source => {
              el(Option, attrs=[Value(source.key())], [
                Text(t(ProcLabel(source)) + " · " + source.path()),
              ])
            }),
            el(Option, attrs=[Value(@model.KERNEL_KEY)], [Text(t(KernelTitle))]),
          ],
        ),
        el(Div, attrs=[Inline(proc_actions)], [
          button({ id: ProcRead, label: t(ProcRead), }),
          el(Label, [
            Void(Input, [Type("checkbox"), Id(ProcTail), Disabled]),
            Text(t(ProcTail)),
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
            [Text(t(if tf { TfActions } else { SystemActions }))],
          ),
          ..if tf {
            []
          } else {
            [el(P, [Text(t(RescueGuide))])]
          },
        ]
      } else {
        []
      },
    ],
  )
}

///|
fn dns_card(lang : @ui.Locale) -> View {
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
fn clients_card(lang : @ui.Locale) -> View {
  let t = key => lang.text(key)
  card(
    "leases",
    t(Leases),
    "monitor",
    tools=[el(Span, attrs=[Id(LeaseCount)], [])],
    [
      el(Span, attrs=[Id(ServiceHealth), Role("status")], []),
      el(
        Div,
        attrs=[
          Class("ui-split-row"),
          Inline(@design.split_row),
          Class("ui-evidence"),
          Inline(evidence_style),
        ],
        [el(Span, [Text(t(LeaseInfo))]), el(Span, attrs=[Id(LeaseWhen)], [])],
      ),
      ..lease_rows(lang, expandable=true),
    ],
  )
}

///|
fn trial_panel(
  lang : @ui.Locale,
  form : @ui.TrialEditor,
  fields : Array[View],
) -> View {
  editor_panel(
    Panel(form.editor),
    [
      ..fields,
      actions([
        button(
          { id: form.apply, label: lang.text(form.apply_label), },
          disabled=true,
        ),
        button({ id: form.confirm, label: lang.text(Confirm), }, disabled=true),
        feedback(form.result),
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
) -> View {
  disclosure(
    Toggle(editor),
    (ToggleLabel(editor), lang.text(Settings)),
    title=label,
    heading=EditorTitle(editor),
    panel=Panel(editor),
    indicator=page_symbol("chevron-down"),
  )
}

///|
fn network_heading(
  title : String,
  symbol : String,
  editor? : @ui.Editor,
) -> View {
  let id = editor.map(id => @ui.Element::EditorTitle(id))
  heading(title, icon=page_symbol(symbol), id?)
}

///|
fn restart_panel(lang : @ui.Locale) -> View {
  fn pending(id : @ui.Element, label : @ui.Message) -> View {
    button({ id, label: lang.text(label), }, disabled=true)
  }
  group([
    pending(ServiceRestartRefresh, ServiceRestartRefresh),
    actions([
      pending(ServiceRestartDns, ServiceRestartDns),
      pending(ServiceRestartDhcp, ServiceRestartDhcp),
    ]),
    actions([
      pending(ServiceRestartHttps, ServiceRestartHttps),
      pending(ServiceRestartNtp, ServiceRestartNtp),
    ]),
    pending(ServiceRestartManager, ServiceRestartManager),
    pending(ServiceRestartNetwork, ServiceRestartNetwork),
    @panels.service_restart.view(key => lang.text(key)),
    feedback(ServiceRestartFeedback),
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
  split_row([
    network_heading(title, symbol, editor~),
    editor_toggle(lang, editor, toggle),
  ])
}

///|
/// Both service adapters populate the same four text cells. Only the
/// router paginates. The AP has at most four rows.
fn lease_rows(lang : @ui.Locale, expandable~ : Bool) -> Array[View] {
  let t = key => lang.text(key)
  [
    el(Span, attrs=[Id(LeaseEmpty)], [Text(t(Reading))]),
    el(Ul, attrs=[Id(Leases)], []),
    ..if expandable {
      [
        el(
          Button,
          attrs=[
            Id(LeaseToggle),
            Type("button"),
            AriaControls(Leases),
            AriaExpanded(false),
          ],
          [Text(t(ShowAll))],
        ),
      ]
    } else {
      []
    },
    el(Template, attrs=[Id(LeaseRow)], [
      el(Li, [
        el(Strong, attrs=[Dir("auto")], []),
        el(Span, attrs=[Dir("ltr")], []),
        el(Span, attrs=[Dir("ltr")], []),
        el(Span, []),
      ]),
    ]),
  ]
}
