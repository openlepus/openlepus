///|
using @profiles {type Profile}

///|
priv struct Dashboard {
  cards : Array[@ui.Card]
  router : Bool
  tf : Bool
  lang : @ui.Locale
  scope : String
  periods : Array[Int32]
  selected : Int32
}

///|
fn icon(name : String, theme~ : Bool = false) -> Html {
  let attrs : Array[Attribute] = [Href("/icons.svg#" + name)]
  if theme {
    attrs.push(Id(ThemeIcon))
  }
  el(Svg, attrs=[Class("icon"), AriaHidden(true)], [el(Use, attrs~, [])])
}

///|
fn icon_button(
  symbol : String,
  label : String,
  attrs : Array[Attribute],
  theme~ : Bool = false,
) -> Html {
  el(
    Button,
    attrs=[
      Inline(@design.icon_control),
      Type("button"),
      AriaLabel(label),
      Title(label),
      ..attrs,
    ],
    [icon(symbol, theme~)],
  )
}

///|
fn brand() -> Html {
  div("brand", [
    Void(Img, [Src(@assets.MARK_PATH), Alt(""), Width("36"), Height("36")]),
    Text("OpenLepus OS"),
  ])
}

///|
fn header(lang : @ui.Locale, scope : String) -> Html {
  el(Header, [
    el(Div, attrs=[Inline(@design.split_row), Class("wrap")], [
      brand(),
      actions([
        el(Span, attrs=[Inline(@design.scope_hint)], [
          icon("shield-check"),
          Text(scope),
        ]),
        el(Span, attrs=[Inline(@design.separator)], []),
        el(
          Button,
          attrs=[
            Id(Language),
            Inline(@design.icon_control),
            Type("button"),
            AriaLabel(lang.text(Language) + " · " + lang.text(SwitchLanguage)),
            Title(lang.text(SwitchLanguage)),
          ],
          [Text(lang.text(Language))],
        ),
        icon_button("contrast", lang.text(Theme), theme=true, [
          Id(Theme),
          AriaPressed(false),
        ]),
        icon_button("circle-question-mark", lang.text(Help), [
          Commandfor(Help),
          Command("show-modal"),
        ]),
      ]),
    ]),
  ])
}

///|
fn card(
  name : String,
  title : String,
  symbol : String,
  tools~ : Array[Html] = [],
  body : Array[Html],
) -> Html {
  let id = @ui.Element::Heading(name)
  let heading = el(H2, attrs=[Id(id)], [icon(symbol), Text(title)])
  let top = if tools.is_empty() {
    heading
  } else {
    el(Div, attrs=[Inline(@design.split_row)], [heading, ..tools])
  }
  el(
    Section,
    attrs=[Inline(@design.card), Class(name), AriaLabelledby([id])],
    [top, ..body],
  )
}

///|
fn device_card(lang : @ui.Locale) -> Html {
  card("device", lang.text(Device), "server", [
    el(Div, attrs=[Class("product"), AriaHidden(true)], [
      Void(Img, [Class("gateway"), Src("/gateway.webp"), Alt("")]),
      Void(Img, [Class("emblem"), Src(@assets.MARK_PATH), Alt("")]),
    ]),
    el(Dl, [
      el(Dt, [Text(lang.text(Hostname))]),
      el(Dd, attrs=[Class("name")], [
        el(Span, attrs=[Id(Hostname), Dir("auto")], [Text("—")]),
        icon_button("copy", lang.text(Copy), [Id(Copy), Disabled]),
      ]),
      el(Dt, [Text(lang.text(Uptime))]),
      el(Dd, attrs=[Id(Uptime)], [Text("—")]),
    ]),
    el(Span, attrs=[Id(Notice), Role("status")], []),
  ])
}

///|
fn gauge(lang : @ui.Locale) -> Html {
  let circle : Array[Attribute] = [Cx(60), Cy(60), R(54)]
  div("gauge", [
    el(Svg, attrs=[ViewBox("0 0 120 120"), AriaHidden(true)], [
      el(Circle, attrs=circle, []),
      el(
        Circle,
        attrs=[Id(Bar), ..circle, PathLength(100), StrokeDasharray("0 100")],
        [],
      ),
    ]),
    el(Strong, attrs=[Id(Percent)], [Text("—")]),
    Text(lang.text(Usage)),
  ])
}

///|
fn memory_card(lang : @ui.Locale) -> Html {
  let metrics = [
    (@ui.Element::Total, lang.text(Total)),
    (Used, lang.text(Used)),
    (Available, lang.text(Available)),
  ]
  card(
    "memory",
    lang.text(Memory),
    "memory-stick",
    tools=[
      icon_button("info", lang.text(MemoryHelp), [
        Popovertarget(Calculation),
        Class("tip"),
      ]),
      el(P, attrs=[Id(Calculation), Popover], [Text(lang.text(MemoryInfo))]),
    ],
    [
      div("allocation", [
        gauge(lang),
        el(
          Dl,
          metrics.map(metric => {
            el(Div, [
              el(Dt, [Text(metric.1)]),
              el(Dd, attrs=[Id(metric.0)], [Text("—")]),
            ])
          }),
        ),
      ]),
    ],
  )
}

///|
fn Dashboard::period_selector(self : Dashboard) -> Html {
  let lang = self.lang
  el(
    Div,
    attrs=[Class("segments"), Role("group"), AriaLabel(lang.text(Period))],
    self.periods.map(seconds => {
      el(
        Button,
        attrs=[
          Id(Range(seconds)),
          DataRange(seconds),
          AriaPressed(seconds == self.selected),
        ],
        [Text(lang.text(Minutes(minutes=(seconds / 60).to_string())))],
      )
    }),
  )
}

///|
fn Dashboard::help_dialog(self : Dashboard) -> Html {
  let lang = self.lang
  el(
    Dialog,
    attrs=[Id(Help), AriaLabelledby([HelpTitle])],
    [
      el(Div, attrs=[Inline(@design.split_row)], [
        el(H2, attrs=[Id(HelpTitle)], [Text(lang.text(Help))]),
        icon_button("x", lang.text(Close), [Commandfor(Help), Command("close")]),
      ]),
      el(H3, [Text(self.scope)]),
      el(P, [Text(lang.text(if self.router { NetworkInfo } else { HostInfo }))]),
      ..if self.cards.contains(Throughput) {
        [
          el(H3, [Text(lang.text(RateTitle))]),
          el(P, [Text(lang.text(RateInfo))]),
        ]
      } else {
        []
      },
      el(H3, [Text(lang.text(Interruptions))]),
      el(P, [Text(lang.text(RecoveryInfo))]),
      el(H3, [Text(lang.text(Trend))]),
      el(P, [Text(lang.text(TrendInfo))]),
    ],
  )
}

///|
fn Dashboard::view(self : Dashboard) -> Html {
  let lang = self.lang
  el(Html, attrs=[Id(Page), Lang(lang.tag())], [
    el(Head, [
      Void(Meta, [Charset("utf-8")]),
      Void(Meta, [Name("ui-wasm-main"), Content("/web.wasm")]),
      Void(Meta, [Name("ui-error-target"), Content("feedback")]),
      Void(Meta, [Name("ui-error-status"), Content("status")]),
      Void(Meta, [Name("ui-error-message"), Content(lang.text(LoadFailed))]),
      Void(Meta, [
        Name("viewport"),
        Content("width=device-width,initial-scale=1"),
      ]),
      Void(Meta, [Name("color-scheme"), Content("light dark")]),
      el(Title, [
        Text(
          if self.router {
            lang.text(NetworkOverview) + " · OpenLepus OS"
          } else {
            lang.text(PageTitle)
          },
        ),
      ]),
      Void(Link, [Rel("icon"), Href(@assets.MARK_PATH), Type(@assets.WEBP)]),
      Void(Link, [Rel("stylesheet"), Href("/style.css")]),
      el(Script, attrs=[Type("module"), Src("/bridge.js")], []),
    ]),
    el(Body, [
      header(lang, self.scope),
      el(Main, attrs=[Class("wrap")], [self.status_bar(), self.content()]),
      self.help_dialog(),
    ]),
  ])
}

///|
fn Profile::view(
  self : Profile,
  lang~ : @ui.Locale = ZhCN,
  cards? : Array[@ui.Card],
) -> Html {
  let periods = @ui.trend_windows_seconds()
  let page : Dashboard = {
    lang,
    cards: self.compose(cards.unwrap_or(@ui.card_library())),
    tf: self is Tf,
    router: cards is None && self is (Router | Tf | System),
    scope: match self {
      Router | Tf | System => lang.text(Admin)
      Guest => lang.text(Guest)
      Host => lang.text(Host)
    },
    periods,
    selected: periods[0],
  }
  page.view()
}

///|
/// Collect both locale trees once per profile. Resolve all references before
/// serializing either asset so the same stylesheet serves every variant.
pub fn dashboard_assets(
  optimize~ : Bool = true,
) -> (Array[(Profile, @ui.Locale, String)], String) {
  let styles : StyleRegistry = { entries: [], optimize, }
  let trees = [Profile::Host, Guest, Router, System, Tf].map(profile => {
    let zh = profile.view(lang=ZhCN).lower(styles)
    let en = profile.view(lang=En).lower(styles)
    (profile, zh, en)
  })
  let sheet = dashboard_stylesheet(styles)
  let pages = []
  for tree in trees {
    let (profile, zh, en) = tree
    pages.push((profile, @ui.ZhCN, zh.to_html(en, identify=@ui.Element::id)))
    pages.push((profile, @ui.En, en.to_html(zh, identify=@ui.Element::id)))
  }
  (pages, sheet)
}
