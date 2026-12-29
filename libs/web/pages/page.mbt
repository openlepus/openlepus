///|
using @profiles {type Profile}

///|
priv struct Dashboard {
  cards : Array[@ui.Card]
  mode : PlugMode?
  router : Bool
  tf : Bool
  lang : @ui.Locale
  scope : String
  periods : Array[Int32]
  selected : Int32
}

///|
fn page_symbol(name : String, use_id? : @ui.Element) -> View {
  @view.icon("/icons.svg#" + name, use_id?)
}

///|
fn icon(name : String) -> View {
  page_symbol(name)
}

///|
fn brand() -> View {
  div("brand", [
    Void(Img, [Src(@assets.MARK_PATH), Alt(""), Width("36"), Height("36")]),
    el(Span, [
      Text("OpenLepus "),
      el(Span, attrs=[Class("brand-product")], [Text("Router")]),
    ]),
  ])
}

///|
fn header(lang : @ui.Locale, scope : String) -> View {
  el(Header, [
    el(
      Div,
      attrs=[Class("ui-split-row"), Inline(@design.split_row), Class("wrap")],
      [
        brand(),
        actions([
          el(Span, attrs=[Class("ui-scope-hint"), Inline(@design.scope_hint)], [
            icon("shield-check"),
            Text(scope),
          ]),
          el(Span, attrs=[Class("ui-separator"), Inline(@design.separator)], []),
          el(
            Button,
            attrs=[
              Id(Language),
              Inline(@design.icon_control),
              Type("button"),
              AriaLabel(
                lang.text(Language) + " · " + lang.text(SwitchLanguage),
              ),
              Title(lang.text(SwitchLanguage)),
            ],
            [Text(lang.text(Language))],
          ),
          icon_button(
            Toggle(Theme, false),
            lang.text(Theme),
            icon=page_symbol("contrast", use_id=ThemeIcon),
          ),
          icon_button(
            ShowModal(Help),
            lang.text(Help),
            icon=page_symbol("circle-question-mark"),
          ),
        ]),
      ],
    ),
  ])
}

///|
fn card(
  name : String,
  title : String,
  symbol : String,
  tools~ : Array[View] = [],
  body : Array[View],
) -> View {
  let id = @ui.Element::Heading(name)
  let heading = heading(title, id~, icon=page_symbol(symbol))
  let top = if tools.is_empty() {
    heading
  } else {
    el(
      Div,
      attrs=[Class("ui-split-row"), Inline(@design.split_row)],
      [heading, ..tools],
    )
  }
  el(
    Section,
    attrs=[
      Class("ui-card"),
      Inline(@design.card),
      Class(name),
      AriaLabelledby([id]),
    ],
    [top, ..body],
  )
}

///|
fn device_card(lang : @ui.Locale) -> View {
  card("device", lang.text(Device), "server", [
    el(Div, attrs=[Class("product"), AriaHidden(true)], [
      Void(Img, [Class("gateway"), Src("/gateway.webp"), Alt("")]),
      Void(Img, [Class("emblem"), Src(@assets.MARK_PATH), Alt("")]),
    ]),
    el(Dl, [
      el(Dt, [Text(lang.text(Hostname))]),
      el(Dd, attrs=[Class("name")], [
        el(Span, attrs=[Id(Hostname), Dir("auto")], [Text("—")]),
        icon_button(
          Invoke(Copy),
          lang.text(Copy),
          icon=page_symbol("copy"),
          disabled=true,
        ),
      ]),
      el(Dt, [Text(lang.text(Uptime))]),
      el(Dd, attrs=[Id(Uptime)], [Text("—")]),
    ]),
    el(Span, attrs=[Id(Notice), Role("status")], []),
  ])
}

///|
fn gauge(lang : @ui.Locale) -> View {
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
fn memory_card(lang : @ui.Locale) -> View {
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
      icon_button(
        Popover(Calculation),
        lang.text(MemoryHelp),
        icon=page_symbol("info"),
      ),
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
fn Dashboard::period_selector(self : Dashboard) -> View {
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
fn Dashboard::help_dialog(self : Dashboard) -> View {
  let lang = self.lang
  el(
    Dialog,
    attrs=[Id(Help), AriaLabelledby([HelpTitle])],
    [
      el(Div, attrs=[Class("ui-split-row"), Inline(@design.split_row)], [
        el(H2, attrs=[Id(HelpTitle)], [Text(lang.text(Help))]),
        icon_button(Close(Help), lang.text(Close), icon=page_symbol("x")),
      ]),
      el(H3, [Text(self.scope)]),
      el(P, [
        Text(
          if self.mode is Some(_) {
            if lang is ZhCN {
              "STA 仅统计本机收发。操作前请核对继电器类型。"
            } else {
              "STA counts this device only. Check the relay type before switching."
            }
          } else {
            lang.text(if self.router { NetworkInfo } else { HostInfo })
          },
        ),
      ]),
      ..if self.cards.contains(Throughput) {
        [
          el(H3, [Text(lang.text(RateTitle))]),
          el(P, [
            Text(
              if self.mode is Some(_) {
                if lang is ZhCN {
                  "速率由相邻两次采样的字节差和时间差计算。暂停后可查看最近 60 秒内的样本。"
                } else {
                  "Rates use successive byte counters. Pause to inspect up to 60 seconds of samples."
                }
              } else {
                lang.text(RateInfo)
              },
            ),
          ]),
        ]
      } else {
        []
      },
      el(H3, [Text(lang.text(Interruptions))]),
      el(P, [Text(lang.text(RecoveryInfo))]),
      ..if self.router {
        []
      } else {
        [el(H3, [Text(lang.text(Trend))]), el(P, [Text(lang.text(TrendInfo))])]
      },
    ],
  )
}

///|
fn Dashboard::view(self : Dashboard) -> View {
  let lang = self.lang
  el(Html, attrs=[Id(Page), Lang(lang.tag())], [
    el(Head, [
      Void(Meta, [Charset("utf-8")]),
      Void(Meta, [
        Name("viewport"),
        Content("width=device-width,initial-scale=1"),
      ]),
      Void(Meta, [Name("color-scheme"), Content("light dark")]),
      el(Title, [
        Text(
          if self.router {
            self.overview_title() + " · OpenLepus Router"
          } else {
            lang.text(PageTitle)
          },
        ),
      ]),
      Void(Link, [Rel("icon"), Href(@assets.MARK_PATH), Type(@assets.WEBP)]),
      Void(Link, [Rel("stylesheet"), Href("/style.css")]),
      el(Script, attrs=[Type("module"), Src("/app.js")], []),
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
) -> View {
  let periods = @ui.trend_windows_seconds()
  let page : Dashboard = {
    lang,
    cards: self.compose(cards.unwrap_or(@ui.card_library())),
    mode: None,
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
pub fn dashboard_assets() -> (Array[(Profile, @ui.Locale, String)], String) {
  let styles : StyleRegistry = { entries: [], }
  let trees = [Profile::Host, Guest, Router, System, Tf].map(profile => {
    let zh = profile.view(lang=ZhCN).lower(styles)
    let en = profile.view(lang=En).lower(styles)
    let zh_ids = try! zh.binding_ids(identify=@ui.Element::id)
    let en_ids = try! en.binding_ids(identify=@ui.Element::id)
    guard zh_ids == en_ids else { abort("Locale changed dashboard bindings") }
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

///|
pub(all) enum PlugMode {
  Station
  Setup
  Lab
  Dual
}

///|
/// The plug uses the router view with a smaller catalogue. Keep unsupported
/// editors and their forms out of the firmware.
pub fn plug_assets(mode~ : PlugMode = Lab) -> (String, String) {
  let styles : StyleRegistry = { entries: [], }
  fn tree(lang : @ui.Locale) {
    let page : Dashboard = {
      lang,
      mode: Some(mode),
      router: true,
      tf: false,
      scope: "ESP32",
      cards: match mode {
        Station => [Throughput, Interface(Wan), Device, Memory, Dns, Clients]
        Setup => [Throughput, Device, Memory, Diagnostics, Dns, Clients]
        Dual =>
          [
            Throughput,
            Interface(Wan),
            Interface(Lan),
            Device,
            Memory,
            Dns,
            Clients,
          ]
        Lab =>
          [
            Throughput,
            Interface(Wan),
            Interface(Lan),
            Device,
            Memory,
            Diagnostics,
            Dns,
            Clients,
          ]
      },
      periods: [],
      selected: 0,
    }
    page.view().lower(styles)
  }
  let en = tree(En)
  let zh = tree(ZhCN)
  (
    en.to_html(zh, identify=@ui.Element::id),
    dashboard_stylesheet(styles) + plug_styles(),
  )
}
