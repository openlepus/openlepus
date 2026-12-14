///|
/// Page design selects an ordered subset of the available components.
/// Width, theme and locale do not affect the profile's capabilities.
fn Profile::supports(self : Profile, card : @ui.Card) -> Bool {
  match card {
    Interface(_) | Clients | Settings(Wired | Wireless) =>
      self is (Router | System)
    Settings(System) => self is System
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
fn Dashboard::render_card(self : Dashboard, card : @ui.Card) -> Html {
  let lang = self.lang
  match card {
    Interface(port) => interface_card(lang, port)
    Clients => clients_card(lang)
    Settings(Wireless) => wireless_card(lang)
    Settings(Wired) => settings_card(lang)
    Settings(System) => update_card(lang)
    Device => device_card(lang)
    Memory => memory_card(lang)
    Trend => trend_card(lang, self.period_selector())
  }
}
