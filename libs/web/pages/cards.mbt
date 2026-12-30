///|
/// Page design selects an ordered subset of the available components.
/// Width, theme and locale do not affect the profile's capabilities.
fn Profile::supports(self : Profile, card : @ui.Card) -> Bool {
  match card {
    Throughput
    | Interface(_)
    | Diagnostics
    | Dns
    | Clients
    | Radio
    | Settings(Wired | Wireless) => self is (Router | Tf | System)
    Settings(System) => self is (Tf | System)
    Device | Memory | Trend => true
  }
}

///|
fn Profile::compose(
  self : Profile,
  requested : Array[@ui.Card],
) -> Array[@ui.Card] {
  let selected : Array[@ui.Card] = []
  for card in requested {
    if self.supports(card) && !selected.contains(card) {
      selected.push(card)
    }
  }
  selected
}

///|
fn Dashboard::render_card(self : Dashboard, card : @ui.Card) -> View {
  let lang = self.lang
  match card {
    Throughput => traffic_section(lang)
    Interface(port) => interface_card(lang, port, inline_probe=!self.router)
    Diagnostics =>
      diagnostics_card(
        lang,
        tf=self.tf,
        system=self.cards.contains(Settings(System)),
      )
    Dns => dns_card(lang)
    Clients => clients_card(lang)
    Radio => wireless_card(lang, summary=true, editor=self.router)
    Settings(Wireless) => wireless_card(lang, summary=false, editor=true)
    Settings(Wired) => settings_card(lang)
    Settings(System) => update_card(lang, tf=self.tf)
    Device => device_card(lang)
    Memory => memory_card(lang)
    Trend => trend_card(lang, self.period_selector())
  }
}

///|
/// Only the default router page groups the catalogue by task. An explicit
/// composition retains the caller's order and can mount a single component.
fn Dashboard::content(self : Dashboard) -> View {
  guard self.router else {
    return div("dashboard", self.cards.map(card => self.render_card(card)))
  }
  let network = []
  let details = []
  let controls = []
  for card in self.cards {
    match card {
      Diagnostics | Dns | Clients => details.push(self.render_card(card))
      Throughput | Interface(Wan) => network.push(self.render_card(card))
      Interface(Lan) => {
        network.push(self.render_card(card))
        network.push(gateway_details(self.lang))
      }
      // The default summary and editor share a heading and disclosure.
      Settings(Wireless) => continue
      Radio | Settings(Wired | System) => controls.push(self.render_card(card))
      Device => controls.push(router_system_info(self.lang))
      Memory | Trend => continue
    }
  }
  console_layout(network, controls, details, before=[setup_prompt(self.lang)])
}

///|
fn console_layout(
  network : Array[View],
  controls : Array[View],
  details : Array[View],
  before~ : Array[View] = [],
) -> View {
  div(
    "dashboard console",
    [
      ..before,
      div("network", network),
      div("controls", controls),
      div("network-details", details),
    ],
  )
}

///|
/// Timers are outside the status live region. Updating a second must not
/// announce a new message or steal focus from an editor.
fn Dashboard::status_bar(self : Dashboard) -> View {
  let lang = self.lang
  let reviews = []
  for card in self.cards {
    if card is Settings(editor) {
      if self.tf && editor is System {
        continue
      }
      let target : @ui.Element = match editor {
        Wired => Confirm
        Wireless => WifiConfirm
        System => Accept
      }
      reviews.push(
        el(
          A,
          attrs=[
            Id(Review(editor)),
            Href("#" + target.id()),
            Class("review"),
            DataState("idle"),
          ],
          [
            Text(lang.text(Review(editor))),
            el(Span, attrs=[Id(Remaining(editor)), Role("timer")], []),
            icon("arrow-down"),
          ],
        ),
      )
    }
  }
  el(
    Div,
    attrs=[Class("heading"), Class("wrap"), Id(Status), DataState("loading")],
    [
      el(Div, attrs=[Class("ui-split-row"), Inline(@design.split_row)], [
        el(H1, [Text(self.title)]),
        div("feed", [
          el(Span, attrs=[Id(Live)], [Text(lang.text(Live))]),
          el(Span, attrs=[Id(Updated)], []),
          el(Span, attrs=[Id(Feedback), Role("status")], [
            Text(lang.text(Loading)),
          ]),
        ]),
      ]),
      ..if @ui.page_topics(self.cards).contains(Network) {
        [
          el(P, attrs=[Id(Controller), Role("status")], []),
          el(P, attrs=[Id(Storage), Role("status")], []),
        ]
      } else {
        []
      },
      el(P, attrs=[Class("ui-revision"), Role("status"), Hidden], [
        Text(lang.text(DashboardUpdated)),
      ]),
      div("reviews", reviews),
      ..if self.cards.contains(Settings(System)) {
        [
          div("maintenance", [
            el(Span, attrs=[Id(Maintenance), Role("status")], []),
            write_progress(lang),
          ]),
        ]
      } else {
        []
      },
    ],
  )
}

///|
fn router_system_info(lang : @ui.Locale) -> View {
  system_info(
    lang,
    identity=[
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
    ],
    memory_title=lang.text(Memory),
  )
}
