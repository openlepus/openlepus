///|
fn interface_card(
  lang : @ui.Locale,
  port : @ui.Port,
  inline_probe~ : Bool,
) -> View {
  @panels.port_card(
    lang,
    port,
    heading=(title, symbol) => network_heading(title, symbol),
    details=if port == Wan && inline_probe {
      [gateway_details(lang)]
    } else {
      []
    },
  )
}

///|
fn gateway_details(lang : @ui.Locale) -> View {
  split_row(style=evidence_style, [
    reading(WanSource, placeholder="—"),
    inline_text([
      Text(lang.text(GatewayPing) + " "),
      reading(GatewayTarget, placeholder="—", ltr=true),
      Text(" · "),
      reading(GatewayWhen, placeholder=lang.text(Reading)),
    ]),
    inline_text([
      Text(lang.text(Resolver) + " "),
      reading(WanResolver, placeholder="—", ltr=true),
    ]),
    reading(Internet, placeholder=lang.text(InternetUnverified)),
  ])
}

///|
fn diagnostics_card(lang : @ui.Locale, tf~ : Bool, system~ : Bool) -> View {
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
        form_grid([
          text_input(ProbeTarget, lang.text(ProbeTarget), ltr=true),
          text_input(ProbeResolver, lang.text(ProbeResolver), ltr=true),
        ]),
        actions([
          button(ProbeEcho, lang.text(ProbeEcho)),
          button(ProbeA, lang.text(ProbeA)),
          button(ProbeAAAA, lang.text(ProbeAAAA)),
        ]),
        el(P, attrs=[Id(ProbeStatus), AriaLive("polite")], []),
        el(Pre, attrs=[Id(ProbeOutput), Dir("ltr"), Tabindex(0)], []),
      ]),
      button(ListenerRefresh, lang.text(ListenerRefresh)),
      el(P, attrs=[Id(ListenerStatus), AriaLive("polite")], []),
      el(Pre, attrs=[Id(ListenerRows), Tabindex(0)], []),
      button(ProcessRefresh, lang.text(ProcessRefresh)),
      el(P, attrs=[Id(ProcessStatus), AriaLive("polite")], []),
      el(Pre, attrs=[Id(ProcessRows), Tabindex(0)], []),
      button(SpaceRefresh, lang.text(SpaceRefresh)),
      el(P, attrs=[Id(SpaceRows), AriaLive("polite")], []),
      action_grid(
        @model.NetworkTable::all().map(table => {
          button(@ui.Element::TableButton(table), lang.text(TableButton(table)))
        }),
      ),
      data_table(TableRows, status=TableStatus, ltr=true),
      pagination(
        previous=(TablePrevious, lang.text(TablePrevious)),
        next=(TableNext, lang.text(TableNext)),
      ),
      restart_panel(lang),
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
          button(ProcRead, lang.text(ProcRead)),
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
  editor_panel(
    Panel(form.editor),
    [
      ..fields,
      actions([
        button(form.apply, lang.text(form.apply_label), disabled=true),
        button(form.confirm, lang.text(Confirm), disabled=true),
        feedback(form.result, inline=true),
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
    button(id, lang.text(label), disabled=true)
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
    confirmation(
      ServiceRestartReview,
      Live(ServiceRestartLabel),
      confirm=(ServiceRestartConfirm, lang.text(ConfirmRestart)),
      cancel=(ServiceRestartCancel, lang.text(Cancel)),
    ),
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
